local LrApplication = import 'LrApplication'
local LrFileUtils = import 'LrFileUtils'
local LrPathUtils = import 'LrPathUtils'
local LrTasks = import 'LrTasks'

local PublishServiceProvider = {}

local function safeSegment(value)
	value = tostring(value or ''):gsub('[/\\]+', '-')
	value = value:gsub('[%c]', ''):gsub('^%s+', ''):gsub('%s+$', '')
	if value == '' or value == '.' or value == '..' then return '_' end
	return value
end

local function trimPrefix(value)
	return (tostring(value or ''):gsub('^/+', ''):gsub('/+$', ''))
end

local function appendPath(prefix, segment)
	segment = safeSegment(segment)
	if prefix == '' then return segment end
	return prefix .. '/' .. segment
end

local function prefixFromHierarchy(settings, parents, name)
	local prefix = trimPrefix(settings.objectPrefix)
	for _, parent in ipairs(parents or {}) do
		if parent.remoteCollectionId and parent.remoteCollectionId ~= '' then
			prefix = trimPrefix(parent.remoteCollectionId)
		else
			prefix = appendPath(prefix, parent.name)
		end
	end
	if name and name ~= '' then prefix = appendPath(prefix, name) end
	return prefix
end

local function collectionPrefix(settings, collectionInfo)
	if not collectionInfo or collectionInfo.isDefaultCollection then
		return trimPrefix(settings.objectPrefix)
	end
	if collectionInfo.remoteId and collectionInfo.remoteId ~= '' then
		return trimPrefix(collectionInfo.remoteId)
	end
	return prefixFromHierarchy(settings, collectionInfo.parents, collectionInfo.name)
end

local function objectKey(settings, collectionInfo, photoId, fileName)
	local prefix = collectionPrefix(settings, collectionInfo)
	prefix = appendPath(prefix, 'photo-' .. safeSegment(photoId))
	return appendPath(prefix, fileName)
end

local function publicUrl(settings, key)
	if not settings.publicBaseUrl or settings.publicBaseUrl == '' then return nil end
	return settings.publicBaseUrl:gsub('/+$', '') .. '/' .. require('Uri').encode(key, false)
end

local function thumbnailKey(photoKey)
	local directory = photoKey:match('^(.*)/[^/]+$')
	return (directory and directory .. '/' or '') .. 'thumbnail.jpg'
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
				.. (#details > 0 and (': ' .. table.concat(details, ' \226\128\148 ')) or '')
		end
		return err.message or 'S3 network request failed'
	end
	return tostring(err or 'S3 request failed')
end

local function manifestPhoto(publishedPhoto, settings)
	local photo = publishedPhoto:getPhoto()
	local key = publishedPhoto:getRemoteId()
	local item = {
		id = tostring(key),
		fileName = photo:getRawMetadata('fileName'),
		localIdentifier = photo.localIdentifier,
		url = publishedPhoto:getRemoteUrl() or publicUrl(settings, key),
		thumbnailKey = settings.generateThumbnails ~= false and thumbnailKey(key) or nil,
		thumbnailUrl = settings.generateThumbnails ~= false and publicUrl(settings, thumbnailKey(key)) or nil,
	}
	for _, field in ipairs({ 'title', 'caption', 'creator', 'copyright', 'keywordTagsForExport' }) do
		local value = metadataValue(photo, field)
		if type(value) == 'string' and value ~= '' then item[field] = value end
	end
	return item
end

local function manifestPhotos(publishedPhotos, settings, remoteIdSequence, omitIds)
	local byId, naturalOrder = {}, {}
	for _, publishedPhoto in ipairs(publishedPhotos) do
		local remoteId = tostring(publishedPhoto:getRemoteId() or '')
		if remoteId ~= '' and not (omitIds and omitIds[remoteId]) then
			byId[remoteId] = manifestPhoto(publishedPhoto, settings)
			naturalOrder[#naturalOrder + 1] = remoteId
		end
	end
	local order = remoteIdSequence or naturalOrder
	local result, included = {}, {}
	for _, remoteId in ipairs(order) do
		remoteId = tostring(remoteId)
		if byId[remoteId] and not included[remoteId] then
			result[#result + 1] = byId[remoteId]
			included[remoteId] = true
		end
	end
	for _, remoteId in ipairs(naturalOrder) do
		if byId[remoteId] and not included[remoteId] then
			result[#result + 1] = byId[remoteId]
		end
	end
	return result
end

local function writeManifest(client, settings, prefix, title, photos, remoteIdSequence, omitIds)
	local items = manifestPhotos(photos, settings, remoteIdSequence, omitIds)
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

local function updateDescendantIds(collection, oldPrefix, newPrefix, settings, client)
	local collectionsToRewrite = {}
	local function updateObject(item, isSet)
		local oldId = item:getRemoteId()
		if oldId and oldId:sub(1, #oldPrefix) == oldPrefix then
			local newId = newPrefix .. oldId:sub(#oldPrefix + 1)
			item:setRemoteId(newId)
			local url = publicUrl(settings, newId)
			if url then item:setRemoteUrl(url) end
		end
		if isSet then
			for _, childSet in ipairs(item:getChildCollectionSets()) do updateObject(childSet, true) end
			for _, childCollection in ipairs(item:getChildCollections()) do updateObject(childCollection, false) end
		else
			collectionsToRewrite[#collectionsToRewrite + 1] = item
			for _, photo in ipairs(item:getPublishedPhotos()) do
				local photoId = photo:getRemoteId()
				if photoId and photoId:sub(1, #oldPrefix) == oldPrefix then
					local newPhotoId = newPrefix .. photoId:sub(#oldPrefix + 1)
					photo:setRemoteId(newPhotoId)
					local url = publicUrl(settings, newPhotoId)
					if url then photo:setRemoteUrl(url) end
				end
			end
		end
	end
	local catalog = collection.catalog
	catalog:withPrivateWriteAccessDo(function()
		updateObject(collection, type(collection.getChildCollections) == 'function')
	end, { title = 'Update S3 collection paths' })
	for _, publishedCollection in ipairs(collectionsToRewrite) do
		local prefix = trimPrefix(publishedCollection:getRemoteId())
		writeManifest(client, settings, prefix, publishedCollection:getName(),
			publishedCollection:getPublishedPhotos())
	end
end

local function movePrefix(settings, info)
	local oldPrefix = trimPrefix(info.remoteId)
	if oldPrefix == '' then return end
	local newPrefix = prefixFromHierarchy(settings, info.parents, info.name)
	if newPrefix == oldPrefix then return end
	local client = require('ExportServiceProviderClient').new(settings)
	local listing, err = client:listObjectsAll(oldPrefix .. '/')
	if not listing then error(formatError(err)) end
	for _, object in ipairs(listing.objects) do
		local suffix = object.key:sub(#oldPrefix + 2)
		local response, copyErr = client:copyObject(object.key, newPrefix .. '/' .. suffix)
		if not response then error(formatError(copyErr)) end
	end
	updateDescendantIds(info.publishedCollection, oldPrefix, newPrefix, settings, client)
	for _, object in ipairs(listing.objects) do
		local response, deleteErr = client:deleteObject(object.key)
		if not response then error(formatError(deleteErr)) end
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
	local prefix = collectionPrefix(settings, info)
	local includeMetadata = settings.includeMetadata ~= false

	for index, rendition in exportContext:renditions { stopIfCanceled = true } do
		local success, renderedPath = rendition:waitForRender()
		if progress:isCanceled() then break end
		if not success then
			error('Lightroom could not render a photo for S3 publication: ' .. tostring(renderedPath))
		end
		local targetKey = rendition.publishedPhotoId or objectKey(settings, info,
			rendition.photo.localIdentifier, LrPathUtils.leafName(renderedPath))
		local size = LrFileUtils.fileAttributes(renderedPath).fileSize
		local metadata = includeMetadata and photoMetadata(rendition.photo) or {}
		local response, err = client:putObject(targetKey, renderedPath, size, metadata, 'image/jpeg')
		LrFileUtils.delete(renderedPath)
		if not response then error(formatError(err)) end
		if settings.generateThumbnails ~= false then
			local dimension = math.max(64, math.min(2000, tonumber(settings.thumbnailSize) or 400))
			local thumbData = renderThumbnail(rendition.photo, dimension, dimension)
			local thumbResponse, thumbErr = client:putObjectData(thumbnailKey(targetKey), thumbData, 'image/jpeg')
			if not thumbResponse then error(formatError(thumbErr)) end
		end
		rendition:recordPublishedPhotoId(targetKey)
		local url = publicUrl(settings, targetKey)
		if url then rendition:recordPublishedPhotoUrl(url) end
		progress:setPortionComplete(index, count)
	end

	if info then
		if prefix ~= '' then session:recordRemoteCollectionId(prefix) end
		local collection = exportContext.publishedCollection
		local photos = collection:getPublishedPhotos()
		local manifestUrl = writeManifest(client, settings, prefix, info.name, photos)
		if manifestUrl then session:recordRemoteCollectionUrl(manifestUrl) end
	end
	progress:done()
end

function PublishServiceProvider.deletePhotosFromPublishedCollection(settings, remoteIds, deletedCallback, localCollectionId)
	local client = require('ExportServiceProviderClient').new(settings)
	local deletedIds = {}
	local collection = LrApplication.activeCatalog():getPublishedCollectionByLocalIdentifier(localCollectionId)
	local publishedPhotos = collection and collection:getPublishedPhotos() or {}
	local prefix = collection and trimPrefix(collection:getRemoteId()) or ''
	for _, remoteId in ipairs(remoteIds) do
		local response, err = client:deleteObject(remoteId)
		if not response and not (type(err) == 'table' and err.status == 404) then
			error(formatError(err))
		end
		local thumbnailResponse, thumbnailErr = client:deleteObject(thumbnailKey(tostring(remoteId)))
		if not thumbnailResponse and not (type(thumbnailErr) == 'table' and thumbnailErr.status == 404) then
			error(formatError(thumbnailErr))
		end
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

function PublishServiceProvider.endDialogForCollectionSetSettings(settings, info)
	if info.why ~= 'ok' or not info.publishedCollectionSet then return end
	local remoteId = prefixFromHierarchy(settings, info.parents, info.name)
	setCollectionRemoteId(info.publishedCollectionSet, remoteId, publicUrl(settings, remoteId .. '/'))
end

function PublishServiceProvider.renamePublishedCollection(settings, info)
	movePrefix(settings, info)
end

function PublishServiceProvider.reparentPublishedCollection(settings, info)
	movePrefix(settings, info)
end

function PublishServiceProvider.imposeSortOrderOnPublishedCollection(settings, info, remoteIdSequence)
	local collection = info.publishedCollection
	if not collection then return end
	local prefix = trimPrefix(info.remoteId or collection:getRemoteId())
	local client = require('ExportServiceProviderClient').new(settings)
	writeManifest(client, settings, prefix, info.name, collection:getPublishedPhotos(), remoteIdSequence)
end

function PublishServiceProvider.metadataThatTriggersRepublish()
	return { default = true }
end

function PublishServiceProvider.shouldDeletePhotosFromServiceOnDeleteFromCatalog()
	return 'delete'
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

return PublishServiceProvider
