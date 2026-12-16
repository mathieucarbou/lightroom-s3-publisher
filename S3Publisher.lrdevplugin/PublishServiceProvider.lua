local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'
local PublicationPaths = require 'PublicationPaths'

local PublishServiceProvider = {}
local trimPrefix = PublicationPaths.trimPrefix
local replacePrefix = PublicationPaths.replacePrefix
local prefixFromHierarchy = PublicationPaths.prefixFromHierarchy
local collectionPrefix = PublicationPaths.collectionPrefix
local objectKey = PublicationPaths.objectKey
local thumbnailKey = PublicationPaths.thumbnailKey

local function publicUrl(settings, key)
	if not settings.publicBaseUrl or settings.publicBaseUrl == '' then return nil end
	return settings.publicBaseUrl:gsub('/+$', '') .. '/' .. require('Uri').encode(key, false)
end

local function renderThumbnail(photo, width, height)
	local bytes, failure
	local complete = false
	local request = photo:requestJpegThumbnail(width, height, function(data, err)
		bytes, failure, complete = data, err, true
	end)
	local attempts = 0
	while not complete and attempts < 600 do
		LrTasks.sleep(0.05)
		attempts = attempts + 1
	end
	if not complete then
		error('Timed out while rendering a photo thumbnail')
	end
	if not bytes then error('Could not render a photo thumbnail: ' .. tostring(failure)) end
	return bytes
end

local metadataFields = {
	{ source = 'title', target = 'title' },
	{ source = 'caption', target = 'description' },
	{ source = 'creator', target = 'creator' },
	{ source = 'copyright', target = 'copyright' },
	{ source = 'dateCreated', target = 'date-created' },
	{ source = 'cameraModel', target = 'camera-model' },
	{ source = 'lens', target = 'lens' },
	{ source = 'focalLength', target = 'focal-length' },
	{ source = 'aperture', target = 'aperture' },
	{ source = 'shutterSpeed', target = 'shutter-speed' },
	{ source = 'isoSpeedRating', target = 'iso' },
	{ source = 'keywordTagsForExport', target = 'keywords' },
}

local function metadataValue(photo, source)
	local value = photo:getRawMetadata(source)
	if type(value) ~= 'table' then return value end
	local names = {}
	for _, entry in ipairs(value) do
		local name = entry
		if type(entry) ~= 'string' then
			local ok, keywordName = pcall(function() return entry:getName() end)
			name = ok and keywordName or nil
		end
		if name and name ~= '' then names[#names + 1] = name end
	end
	return #names > 0 and table.concat(names, ', ') or nil
end

local function photoMetadata(photo)
	local result = {}
	for _, field in ipairs(metadataFields) do
		local value = metadataValue(photo, field.source)
		if type(value) == 'string' or type(value) == 'number' then
			if tostring(value) ~= '' then result[field.target] = tostring(value) end
		end
	end
	return result
end

local function formatError(err)
	if type(err) == 'table' then
		if err.status then
			local details = {}
			if err.body and err.body ~= '' then
				local ok, parsed = pcall(function() return require('S3Xml').parseError(err.body) end)
				if ok and parsed then
					if parsed.code then details[#details + 1] = parsed.code end
					if parsed.message then details[#details + 1] = parsed.message end
					if parsed.requestId then details[#details + 1] = 'request ' .. parsed.requestId end
				end
			end
			return 'S3 request failed with HTTP ' .. tostring(err.status)
				.. (#details > 0 and (': ' .. table.concat(details, ' — ')) or '')
		end
		return err.message or 'S3 network request failed'
	end
	return tostring(err or 'S3 request failed')
end

local function deleteObjectIfPresent(client, key)
	local response, err = client:deleteObject(key)
	if response or (type(err) == 'table' and err.status == 404) then return true end
	error(formatError(err))
end

local function manifestPhoto(photo, key, settings)
	local item = {
		id = tostring(key),
		fileName = photo:getRawMetadata('fileName'),
		localIdentifier = photo.localIdentifier,
		url = publicUrl(settings, key),
		thumbnailKey = settings.generateThumbnails ~= false and thumbnailKey(key) or nil,
		thumbnailUrl = settings.generateThumbnails ~= false and publicUrl(settings, thumbnailKey(key)) or nil,
	}
	for _, field in ipairs({ 'title', 'caption', 'creator', 'copyright', 'keywordTagsForExport' }) do
		local value = metadataValue(photo, field)
		if type(value) == 'string' and value ~= '' then item[field] = value end
	end
	return item
end

local function manifestPhotos(publishedPhotos, settings, remoteIdSequence, omitIds, updates, updateOrder)
	local existing = {}
	for _, publishedPhoto in ipairs(publishedPhotos) do
		local remoteId = tostring(publishedPhoto:getRemoteId() or '')
		if remoteId ~= '' then
			existing[#existing + 1] = manifestPhoto(publishedPhoto:getPhoto(), remoteId, settings)
		end
	end
	return require('GalleryManifest').mergePhotos(existing, updates, updateOrder, remoteIdSequence, omitIds)
end

local function writeManifest(client, settings, prefix, title, photos, remoteIdSequence, omitIds, updates, updateOrder)
	local items = manifestPhotos(photos, settings, remoteIdSequence, omitIds, updates, updateOrder)
	local data = require('GalleryManifest').build(title or 'Published Photos', items)
	local manifestKey = prefix == '' and 'gallery.json' or (prefix .. '/gallery.json')
	local response, err = client:putObjectData(manifestKey, data, 'application/json; charset=utf-8')
	if not response then error(formatError(err)) end
	return publicUrl(settings, manifestKey)
end

local function writeManifestItems(client, settings, prefix, title, items)
	local data = require('GalleryManifest').build(title or 'Published Photos', items)
	local manifestKey = prefix == '' and 'gallery.json' or (prefix .. '/gallery.json')
	local response, err = client:putObjectData(manifestKey, data, 'application/json; charset=utf-8')
	if not response then error(formatError(err)) end
	return publicUrl(settings, manifestKey)
end

local function setCollectionRemoteId(collection, remoteId, remoteUrl)
	local catalog = collection.catalog
	catalog:withPrivateWriteAccessDo(function()
		collection:setRemoteId(remoteId)
		if remoteUrl then collection:setRemoteUrl(remoteUrl) end
	end, { title = 'Update S3 published collection' })
end

local function ensureParentSetRemoteIds(settings, publishedCollection)
	if not publishedCollection or type(publishedCollection.getParent) ~= 'function' then return end
	local parents = {}
	local parent = publishedCollection:getParent()
	while parent do
		parents[#parents + 1] = parent
		parent = parent:getParent()
	end

	local hierarchy = {}
	for index = #parents, 1, -1 do
		local collectionSet = parents[index]
		local remoteId = collectionSet:getRemoteId()
		local parentInfo = { name = collectionSet:getName(), remoteCollectionId = remoteId }
		hierarchy[#hierarchy + 1] = parentInfo
		if not remoteId or tostring(remoteId) == '' then
			local newRemoteId = prefixFromHierarchy(settings, hierarchy)
			if newRemoteId ~= '' then
				setCollectionRemoteId(collectionSet, newRemoteId,
					publicUrl(settings, newRemoteId .. '/'))
				parentInfo.remoteCollectionId = newRemoteId
			end
		end
	end
end

local function collectMovePlan(collection, oldPrefix, newPrefix, settings)
	local plan = { collections = {}, photos = {}, manifests = {} }
	local function collectObject(item, isSet)
		local oldId = item:getRemoteId()
		local newId = replacePrefix(oldId, oldPrefix, newPrefix)
		if newId then
			plan.collections[#plan.collections + 1] = { item = item, id = newId, isSet = isSet }
		end
		if isSet then
			for _, childSet in ipairs(item:getChildCollectionSets()) do collectObject(childSet, true) end
			for _, childCollection in ipairs(item:getChildCollections()) do collectObject(childCollection, false) end
			return
		end

		local items = {}
		for _, photo in ipairs(item:getPublishedPhotos()) do
			local oldPhotoId = photo:getRemoteId()
			local newPhotoId = replacePrefix(oldPhotoId, oldPrefix, newPrefix)
			if oldPhotoId and not newPhotoId then
				error('Cannot move the S3 gallery because a published photo is outside its gallery prefix')
			end
			if oldPhotoId and newPhotoId then
				items[#items + 1] = manifestPhoto(photo:getPhoto(), newPhotoId, settings)
				if newPhotoId ~= oldPhotoId then
					plan.photos[#plan.photos + 1] = { item = photo, id = newPhotoId }
				end
			end
		end
		if #items > 0 and not newId then
			error('Cannot move the S3 gallery because a published collection has no stored gallery prefix')
		end
		local prefix = trimPrefix(newId)
		if prefix ~= '' then
			plan.manifests[#plan.manifests + 1] = {
				prefix = prefix,
				title = item:getName(),
				photos = items,
			}
		end
	end

	local catalog = collection.catalog
	catalog:withPrivateWriteAccessDo(function()
		collectObject(collection, type(collection.getChildCollections) == 'function')
	end, { title = 'Plan S3 collection path update' })
	return plan
end

local function updateDescendantIds(collection, plan, settings)
	local catalog = collection.catalog
	catalog:withPrivateWriteAccessDo(function()
		for _, change in ipairs(plan.collections) do
			change.item:setRemoteId(change.id)
			local url = change.isSet
				and publicUrl(settings, change.id .. '/')
				or publicUrl(settings, change.id .. '/gallery.json')
			if url then change.item:setRemoteUrl(url) end
		end
		for _, change in ipairs(plan.photos) do
			change.item:setRemoteId(change.id)
			local url = publicUrl(settings, change.id)
			if url then change.item:setRemoteUrl(url) end
		end
	end, { title = 'Update S3 collection paths' })
end

local function cleanupMoveTargets(client, targetKeys)
	local failures = 0
	for key in pairs(targetKeys) do
			local ok = LrTasks.pcall(deleteObjectIfPresent, client, key)
		if not ok then failures = failures + 1 end
	end
	return failures
end

local function movePrefix(settings, info)
	local oldPrefix = trimPrefix(info.remoteId)
	if oldPrefix == '' then return end
	local newPrefix = prefixFromHierarchy(settings, info.parents, info.name)
	if newPrefix == oldPrefix then return end
	if replacePrefix(newPrefix, oldPrefix, newPrefix) then
		error('A gallery cannot be moved inside its own S3 prefix')
	end
	local client = require('ExportServiceProviderClient').new(settings)
	local listing, err = client:listObjectsAll(oldPrefix .. '/')
	if not listing then error(formatError(err)) end
	local sourceKeys, targetKeys, cleanupTargets = {}, {}, {}
	for _, object in ipairs(listing.objects) do sourceKeys[object.key] = true end
	local targetListing, targetErr = client:listObjectsAll(newPrefix .. '/')
	if not targetListing then error(formatError(targetErr)) end
	for _, object in ipairs(targetListing.objects) do targetKeys[object.key] = true end
	local keyMoves = {}
	for _, object in ipairs(listing.objects) do
		local targetKey = replacePrefix(object.key, oldPrefix, newPrefix)
		if not targetKey then error('S3 returned an object outside the gallery prefix') end
		if targetKey ~= object.key and (sourceKeys[targetKey] or targetKeys[targetKey]) then
			error('Cannot move the S3 gallery because destination object already exists: ' .. targetKey)
		end
		keyMoves[#keyMoves + 1] = { source = object.key, target = targetKey }
	end
	local plan = collectMovePlan(info.publishedCollection, oldPrefix, newPrefix, settings)
	for _, manifest in ipairs(plan.manifests) do
		local manifestKey = manifest.prefix == '' and 'gallery.json' or (manifest.prefix .. '/gallery.json')
		if sourceKeys[manifestKey] then
			error('Cannot move the S3 gallery because destination overlaps a source object: ' .. manifestKey)
		end
		if targetKeys[manifestKey] then
			error('Cannot move the S3 gallery because destination object already exists: ' .. manifestKey)
		end
		keyMoves[#keyMoves + 1] = { source = nil, target = manifestKey }
	end
	local ok, failure = LrTasks.pcall(function()
		for _, move in ipairs(keyMoves) do
			if move.source then
				if move.target ~= move.source then cleanupTargets[move.target] = true end
				local response, copyErr = client:copyObject(move.source, move.target)
				if not response then error(formatError(copyErr)) end
			end
		end
		for _, manifest in ipairs(plan.manifests) do
			local manifestKey = manifest.prefix .. '/gallery.json'
			if not sourceKeys[manifestKey] then cleanupTargets[manifestKey] = true end
			writeManifestItems(client, settings, manifest.prefix, manifest.title, manifest.photos)
		end
		updateDescendantIds(info.publishedCollection, plan, settings)
	end)
	if not ok then
		local cleanupFailures = cleanupMoveTargets(client, cleanupTargets)
		if cleanupFailures > 0 then
			error(tostring(failure) .. '; cleanup of the copied S3 gallery objects also failed')
		end
		error(failure)
	end
	local deleteFailures = 0
	for _, object in ipairs(listing.objects) do
			local ok = LrTasks.pcall(deleteObjectIfPresent, client, object.key)
		if not ok then deleteFailures = deleteFailures + 1 end
	end
	if deleteFailures > 0 then
		LrDialogs.message('Gallery moved with cleanup warnings',
			'The new S3 gallery is active, but some objects remain under the previous prefix. Check S3 permissions and remove the old objects when safe.',
			'warning')
	end
end

function PublishServiceProvider.processRenderedPhotos(functionContext, exportContext)
	local settings = exportContext.propertyTable
	local client = require('ExportServiceProviderClient').new(settings)
	local session = exportContext.exportSession
	local count = session:countRenditions()
	local progress = exportContext:configureProgress {
		title = count == 1 and 'Publishing one photo to S3' or ('Publishing ' .. count .. ' photos to S3'),
	}
	local info = exportContext.publishedCollectionInfo
	if info then ensureParentSetRemoteIds(settings, exportContext.publishedCollection) end
	local prefix = collectionPrefix(settings, info)
	local includeMetadata = settings.includeMetadata ~= false
	local manifestUpdates, manifestUpdateOrder = {}, {}
	local function rememberForManifest(photo, key)
		key = tostring(key or '')
		if key == '' then return end
		if not manifestUpdates[key] then manifestUpdateOrder[#manifestUpdateOrder + 1] = key end
		manifestUpdates[key] = manifestPhoto(photo, key, settings)
	end

	for index, rendition in exportContext:renditions { stopIfCanceled = true } do
		if progress:isCanceled() then break end
		if rendition.wasSkipped then
			if rendition.publishedPhotoId then
				rendition:recordPublishedPhotoId(rendition.publishedPhotoId)
				rememberForManifest(rendition.photo, rendition.publishedPhotoId)
			end
		else
			local success, renderedPath = rendition:waitForRender()
			if progress:isCanceled() then
				if success and renderedPath then LrFileUtils.delete(renderedPath) end
				break
			end
			if not success then
				error('Lightroom could not render a photo for S3 publication: ' .. tostring(renderedPath))
			end
			local targetKey = rendition.publishedPhotoId or objectKey(settings, info,
				rendition.photo.localIdentifier, LrPathUtils.leafName(renderedPath))
			local ok, failure = LrTasks.pcall(function()
				local attributes = LrFileUtils.fileAttributes(renderedPath)
				local size = attributes and attributes.fileSize
				if not size then error('Lightroom did not provide the rendered photo file size') end
				local metadata = includeMetadata and photoMetadata(rendition.photo) or {}
				local response, err = client:putObject(targetKey, renderedPath, size, metadata, 'image/jpeg')
				if not response then error(formatError(err)) end
				if settings.generateThumbnails ~= false then
					local dimension = math.max(64, math.min(2000, tonumber(settings.thumbnailSize) or 400))
					local thumbData = renderThumbnail(rendition.photo, dimension, dimension)
					local thumbResponse, thumbErr = client:putObjectData(thumbnailKey(targetKey), thumbData, 'image/jpeg')
					if not thumbResponse then error(formatError(thumbErr)) end
				else
					deleteObjectIfPresent(client, thumbnailKey(targetKey))
				end
			end)
			LrFileUtils.delete(renderedPath)
			if not ok then error(failure) end
			rendition:recordPublishedPhotoId(targetKey)
			local url = publicUrl(settings, targetKey)
			if url then rendition:recordPublishedPhotoUrl(url) end
			rememberForManifest(rendition.photo, targetKey)
		end
		progress:setPortionComplete(index, count)
	end

	if info then
		if prefix ~= '' then session:recordRemoteCollectionId(prefix) end
		local collection = exportContext.publishedCollection
		local photos = collection and collection:getPublishedPhotos() or {}
		local manifestUrl = writeManifest(client, settings, prefix, info.name, photos,
			nil, nil, manifestUpdates, manifestUpdateOrder)
		if manifestUrl then session:recordRemoteCollectionUrl(manifestUrl) end
	end
	progress:done()
end

function PublishServiceProvider.deletePhotosFromPublishedCollection(settings, remoteIds, deletedCallback, localCollectionId)
	local client = require('ExportServiceProviderClient').new(settings)
	local deletedIds = {}
	local collection = LrApplication.activeCatalog():getPublishedCollectionByLocalIdentifier(localCollectionId)
	local publishedPhotos = collection and collection:getPublishedPhotos() or {}
	local collectionInfo = collection and collection:getCollectionInfoSummary()
	local prefix = ''
	if collectionInfo and collectionInfo.isDefaultCollection then
		prefix = trimPrefix(settings.objectPrefix)
	elseif collectionInfo then
		prefix = trimPrefix(collectionInfo.remoteId or collection:getRemoteId())
	end
	for _, remoteId in ipairs(remoteIds) do
		deleteObjectIfPresent(client, remoteId)
		deleteObjectIfPresent(client, thumbnailKey(tostring(remoteId)))
		deletedIds[tostring(remoteId)] = true
		if collection then writeManifest(client, settings, prefix, collection:getName(), publishedPhotos, nil, deletedIds) end
		deletedCallback(remoteId)
	end
end

function PublishServiceProvider.deletePublishedCollection(settings, info)
	local prefix = trimPrefix(info.remoteId)
	if prefix == '' then return end
	local deleted, err = require('ExportServiceProviderClient').new(settings):deletePrefix(prefix .. '/')
	if not deleted then error(formatError(err)) end
end

function PublishServiceProvider.renamePublishedCollection(settings, info)
	movePrefix(settings, info)
end

function PublishServiceProvider.reparentPublishedCollection(settings, info)
	movePrefix(settings, info)
end

function PublishServiceProvider.imposeSortOrderOnPublishedCollection(settings, info, remoteIdSequence)
	local remoteId = info.remoteCollectionId
	if not remoteId or remoteId == '' then
		remoteId = prefixFromHierarchy(settings, info.parents, info.name)
	end
	local prefix = trimPrefix(remoteId)
	local manifestKey = prefix == '' and 'gallery.json' or (prefix .. '/gallery.json')
	local client = require('ExportServiceProviderClient').new(settings)
	local response, err = client:getObject(manifestKey)
	if not response then error(formatError(err)) end
	local ok, sortedManifest = pcall(function()
		return require('GalleryManifest').reorder(response.body, remoteIdSequence or {})
	end)
	if not ok then error('Could not update the gallery order: ' .. tostring(sortedManifest)) end
	local saved, saveErr = client:putObjectData(manifestKey, sortedManifest,
		'application/json; charset=utf-8')
	if not saved then error(formatError(saveErr)) end
end

function PublishServiceProvider.metadataThatTriggersRepublish()
	return { default = true }
end

function PublishServiceProvider.shouldDeletePhotosFromServiceOnDeleteFromCatalog()
	-- Let Lightroom ask for confirmation before deleting the S3 copy.
	return nil
end

function PublishServiceProvider.getCollectionBehaviorInfo()
	return {
		defaultCollectionName = 'Published Photos',
		defaultCollectionCanBeDeleted = false,
		canAddCollection = true,
	}
end

function PublishServiceProvider.validatePublishedCollectionName(name)
	if type(name) ~= 'string' or name == '' or name:find('[%c]') then
		return false, 'Collection names must contain visible characters.'
	end
	return true
end

PublishServiceProvider.supportsCustomSortOrder = true
PublishServiceProvider.titleForPublishedCollection = 'Gallery'
PublishServiceProvider.titleForPublishedCollection_standalone = 'Gallery'
PublishServiceProvider.titleForPublishedCollectionSet = 'Gallery Folder'
PublishServiceProvider.titleForPublishedCollectionSet_standalone = 'Gallery Folder'
PublishServiceProvider.titleForPublishedSmartCollection = 'Smart Gallery'
PublishServiceProvider.titleForPublishedSmartCollection_standalone = 'Smart Gallery'

return PublishServiceProvider
