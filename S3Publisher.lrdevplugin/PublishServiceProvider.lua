local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrExportSession = import 'LrExportSession'
local LrFileUtils = import 'LrFileUtils'
local LrLogger = import 'LrLogger'
local LrPathUtils = import 'LrPathUtils'
local LrProgressScope = import 'LrProgressScope'
local LrTasks = import 'LrTasks'
local PublicationPaths = require 'PublicationPaths'
local VariantPresets = require 'VariantPresets'
local MimeTypes = require 'MimeTypes'

local logger = LrLogger('S3Publisher')
logger:enable('logfile')

local function loggedCallback(name, callback)
	return function(...)
		local stage = 'starting'
		local function setStage(value) stage = value end
		local arguments = { ... }
		local argumentCount = select('#', ...)
		arguments[argumentCount + 1] = setStage
		local ok, failure = LrTasks.pcall(function()
			return callback(unpack(arguments, 1, argumentCount + 1))
		end)
		if not ok then
			local message = name .. ' failed during ' .. stage .. ': ' .. tostring(failure)
			logger:error(message)
			error(message)
		end
	end
end

local PublishServiceProvider = {}
local trimPrefix = PublicationPaths.trimPrefix
local replacePrefix = PublicationPaths.replacePrefix
local prefixFromHierarchy = PublicationPaths.prefixFromHierarchy
local collectionPrefix = PublicationPaths.collectionPrefix
local objectKey = PublicationPaths.objectKey
local thumbnailKey = PublicationPaths.thumbnailKey
local variantKey = PublicationPaths.variantKey
local variantsPrefix = PublicationPaths.variantsPrefix

local function originalVariantSelected(settings)
	return VariantPresets.originalSelected(settings)
end

local function publicUrl(settings, key)
	if not settings.publicBaseUrl or settings.publicBaseUrl == '' then return nil end
	return settings.publicBaseUrl:gsub('/+$', '') .. '/' .. require('Uri').encode(key, false)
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
	{ source = 'duration', target = 'duration' },
	{ source = 'frameRate', target = 'frame-rate' },
}

local function metadataValue(photo, source)
	-- Lightroom raises "Unknown key" for metadata fields that are unavailable
	-- on a particular photo (for example, an unset title). Treat those fields
	-- as absent so optional metadata never prevents publication. Raw metadata
	-- reads must run inside the catalog's read-access gate.
	local value
	local ok = LrTasks.pcall(function()
		LrApplication.activeCatalog():withReadAccessDo(function()
			value = photo:getRawMetadata(source)
		end)
	end)
	if not ok then return nil end
	if type(value) ~= 'table' then return value end
	local names = {}
	for _, entry in ipairs(value) do
		local name = entry
		if type(entry) ~= 'string' then
			local ok, keywordName = LrTasks.pcall(function() return entry:getName() end)
			name = ok and keywordName or nil
		end
		if name and name ~= '' then names[#names + 1] = name end
	end
	return #names > 0 and table.concat(names, ', ') or nil
end

local function formattedMetadataValue(photo, source)
	-- Lightroom's own publish sample reads display metadata this way. It is
	-- available on the task's photo object without a catalog access gate.
	local ok, value = LrTasks.pcall(function() return photo:getFormattedMetadata(source) end)
	if not ok or type(value) ~= 'string' or value == '' then return nil end
	return value
end

local function keywordValues(photo)
	-- The SDK exposes keywordTagsForExport as a display string; `keywords` is
	-- the array of LrKeyword objects needed for a structured JSON array.
	local result = {}
	local ok = LrTasks.pcall(function()
		LrApplication.activeCatalog():withReadAccessDo(function()
			for _, entry in ipairs(photo:getRawMetadata('keywords') or {}) do
				local name = entry
				if type(entry) ~= 'string' then
					local nameOk, keywordName = LrTasks.pcall(function() return entry:getName() end)
					name = nameOk and keywordName or nil
				end
				if type(name) == 'string' and name ~= '' then result[#result + 1] = name end
			end
		end)
	end)
	if ok and #result > 0 then return result end
	-- Match Lightroom's own Flickr sample: keywordTagsForExport is a comma
	-- separated display string. Use it as a fallback when raw keyword objects
	-- are unavailable on a published-photo proxy.
	local display = formattedMetadataValue(photo, 'keywordTagsForExport')
	if not display then return nil end
	for keyword in display:gmatch('[^,]+') do
		local normalized = keyword:gsub('^%s+', ''):gsub('%s+$', '')
		if normalized ~= '' then result[#result + 1] = normalized end
	end
	return #result > 0 and result or nil
end

local function photoMetadata(photo)
	local result = {}
	for _, field in ipairs(metadataFields) do
		local value
		if field.source == 'title' or field.source == 'caption'
			or field.source == 'keywordTagsForExport' then
			value = formattedMetadataValue(photo, field.source)
		else
			value = metadataValue(photo, field.source)
		end
		if type(value) == 'string' or type(value) == 'number' then
			if tostring(value) ~= '' then result[field.target] = tostring(value) end
		end
	end
	return result
end

local function nowIso8601()
	return os.date('!%Y-%m-%dT%H:%M:%SZ')
end

local function isVideo(photo)
	local value = photo:getRawMetadata('isVideo')
	return value == true or photo:getRawMetadata('fileFormat') == 'VIDEO'
end

local function primaryRenditionSelected(settings, photo)
	-- The Images panel controls photos. Lightroom's separate Video panel governs
	-- whether videos are exported; their source file is always the primary object.
	return isVideo(photo) or originalVariantSelected(settings)
end

local function preferredPhotoObjectKey(settings, photoKey, photo)
	if primaryRenditionSelected(settings, photo) then return photoKey end
	local selected = VariantPresets.selected(settings)
	return selected[1] and variantKey(photoKey, selected[1].id) or photoKey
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
					if parsed.code == 'SignatureDoesNotMatch' and err.requestInfo then
						details[#details + 1] = 'object ' .. tostring(err.requestInfo.objectKey or '')
						details[#details + 1] = 'signed headers ' .. tostring(err.requestInfo.signedHeaders or '')
					end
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

local function deletePhotoObjects(client, key)
	deleteObjectIfPresent(client, key)
	deleteObjectIfPresent(client, thumbnailKey(key))
	local listing, err = client:listObjectsAll(variantsPrefix(key))
	if not listing then error(formatError(err)) end
	for _, object in ipairs(listing.objects) do deleteObjectIfPresent(client, object.key) end
end

local function photoDimensions(photo)
	local dimensions = photo:getRawMetadata('croppedDimensions')
	if type(dimensions) ~= 'table' then dimensions = photo:getRawMetadata('dimensions') end
	return type(dimensions) == 'table' and dimensions or nil
end

local function exportSettingsForVariant(settings, preset)
	local result = {}
	for key, value in pairs(settings) do
		if type(key) == 'string' and key:sub(1, 3) == 'LR_' then result[key] = value end
	end
	result.LR_format = 'JPEG'
	result.LR_export_colorSpace = 'sRGB'
	result.LR_jpeg_quality = VariantPresets.quality(settings) / 100
	result.LR_jpeg_useLimitSize = false
	result.LR_size_doConstrain = true
	result.LR_size_doNotEnlarge = true
	result.LR_size_resizeType = 'longEdge'
	result.LR_size_maxWidth = preset.maxEdge
	result.LR_size_maxHeight = preset.maxEdge
	result.LR_size_units = 'pixels'
	result.LR_export_destinationType = 'tempFolder'
	-- LrExportSession requires a destination path prefix even when Lightroom
	-- writes to its managed temporary folder.
	result.LR_export_destinationPathPrefix = LrPathUtils.getStandardFilePath('temp')
	result.LR_reimportExportedPhoto = false
	result.LR_collisionHandling = 'overwrite'
	return result
end

local function renderAndUploadVariants(photo, settings, photoKey, client, metadata, progressStep, selectedOverride)
	if isVideo(photo) then return {} end
	local selected = selectedOverride or VariantPresets.selected(settings)
	local uploaded = {}
	for _, preset in ipairs(selected) do
		local session = LrExportSession {
			photosToExport = { photo },
			exportSettings = exportSettingsForVariant(settings, preset),
		}
		session:doExportOnCurrentTask()
		local gotRendition = false
		for _, rendition in session:renditions() do
			gotRendition = true
			local success, renderedPath = rendition:waitForRender()
			if not success then
				error('Lightroom could not render the ' .. preset.title .. ' variant: ' .. tostring(renderedPath))
			end
			local ok, failure = LrTasks.pcall(function()
				local attributes = LrFileUtils.fileAttributes(renderedPath)
				local size = attributes and attributes.fileSize
				if not size then error('Lightroom did not provide the ' .. preset.title .. ' file size') end
				local key = variantKey(photoKey, preset.id)
				local response, err = client:putObject(key, renderedPath, size, metadata, 'image/jpeg')
				if not response then error(formatError(err)) end
				local width, height = VariantPresets.dimensions(photoDimensions(photo), preset.maxEdge)
				local descriptor = {
					id = preset.id,
					label = preset.title,
					maxEdge = preset.maxEdge,
					key = key,
					url = publicUrl(settings, key),
					format = 'JPEG',
					contentType = 'image/jpeg',
				}
				if width and height then
					descriptor.width = width
					descriptor.height = height
				end
				uploaded[#uploaded + 1] = descriptor
			end)
			LrFileUtils.delete(renderedPath)
			if not ok then error(failure) end
			progressStep()
		end
		if not gotRendition then error('Lightroom did not create the ' .. preset.title .. ' rendition') end
	end
	return uploaded
end

local function removeUnselectedVariants(client, photoKey, selectedVariants)
	local keep = {}
	for _, preset in ipairs(selectedVariants) do keep[variantKey(photoKey, preset.id)] = true end
	local listing, err = client:listObjectsAll(variantsPrefix(photoKey))
	if not listing then error(formatError(err)) end
	for _, object in ipairs(listing.objects) do
		if not keep[object.key] then deleteObjectIfPresent(client, object.key) end
	end
	-- Remove the fixed-size thumbnail created by versions before selectable variants.
	local legacyThumbnail = thumbnailKey(photoKey)
	if legacyThumbnail ~= photoKey then deleteObjectIfPresent(client, legacyThumbnail) end
end

local function variantDescriptors(photo, key, settings)
	local descriptors = {}
	local dimensions = photoDimensions(photo)
	if primaryRenditionSelected(settings, photo) then
		local fileName = tostring(key):match('[^/]+$') or tostring(key)
		local descriptor = {
			id = 'original',
			label = 'Original',
			key = key,
			url = publicUrl(settings, key),
			fileName = fileName,
			format = (fileName:match('%.([^%.]+)$') or 'UNKNOWN'):upper(),
			contentType = MimeTypes.forFileName(fileName),
		}
		if dimensions then
			descriptor.width = tonumber(dimensions.width)
			descriptor.height = tonumber(dimensions.height)
		end
		descriptors[#descriptors + 1] = descriptor
	end
	if isVideo(photo) then return descriptors end
	for _, preset in ipairs(VariantPresets.selected(settings)) do
		local width, height = VariantPresets.dimensions(dimensions, preset.maxEdge)
		local objectKey = variantKey(key, preset.id)
		local descriptor = {
			id = preset.id,
			label = preset.title,
			maxEdge = preset.maxEdge,
			key = objectKey,
			fileName = objectKey:match('[^/]+$') or objectKey,
			url = publicUrl(settings, objectKey),
			format = 'JPEG',
			contentType = 'image/jpeg',
		}
		if width and height then
			descriptor.width = width
			descriptor.height = height
		end
		descriptors[#descriptors + 1] = descriptor
	end
	return descriptors
end

local function availableVariantDescriptors(client, photo, key, settings)
	local listing, err = client:listObjectsAll(variantsPrefix(key))
	if not listing then error(formatError(err)) end
	local found = {}
	for _, object in ipairs(listing.objects) do found[object.key] = true end
	local available = {}
	for _, descriptor in ipairs(variantDescriptors(photo, key, settings)) do
		local exists = found[descriptor.key]
		if descriptor.id == 'original' then
			local head, headErr = client:headObject(key)
			if not head and not (type(headErr) == 'table' and headErr.status == 404) then
				error(formatError(headErr))
			end
			exists = head ~= nil
		end
		if exists then available[#available + 1] = descriptor end
	end
	return available
end

local function setVariantAliases(item, variants)
	item.variants = variants or {}
	item.thumbnailKey, item.thumbnailUrl, item.original = nil, nil, nil
	for _, variant in ipairs(item.variants) do
		if variant.id == 'original' then
			item.original = {
				key = variant.key,
				url = variant.url,
				fileName = variant.fileName,
				format = variant.format,
				contentType = variant.contentType,
				width = variant.width,
				height = variant.height,
			}
		end
		if variant.id == 'small' then
			item.thumbnailKey, item.thumbnailUrl = variant.key, variant.url
		end
	end
	local preferred = item.variants[1]
	if preferred then
		item.key = preferred.key
		item.url = preferred.url
		item.fileName = preferred.fileName
		item.format = preferred.format
		item.contentType = preferred.contentType
	else
		item.key, item.url, item.fileName, item.format, item.contentType = nil, nil, nil, nil, nil
	end
	return item
end

local function manifestPhoto(photo, key, settings, variants)
	local fileName = tostring(key):match('[^/]+$') or tostring(key)
	local contentType = MimeTypes.forFileName(fileName)
	local format = fileName:match('%.([^%.]+)$')
	format = format and format:upper() or 'UNKNOWN'
	local dimensions = photoDimensions(photo)
	local video = isVideo(photo)
	local available = {}
	if primaryRenditionSelected(settings, photo) then
		local original = variantDescriptors(photo, key, settings)[1]
		available[#available + 1] = original
	end
	for _, variant in ipairs(variants or {}) do
		if variant.id ~= 'original' then available[#available + 1] = variant end
	end
	table.sort(available, function(left, right)
		local leftPriority = left.id == 'original' and math.huge or tonumber(left.maxEdge) or 0
		local rightPriority = right.id == 'original' and math.huge or tonumber(right.maxEdge) or 0
		return leftPriority > rightPriority
	end)
	local primary = available[1]
	if not primary then error('Select Original or at least one JPEG variant before publishing') end
	local item = {
		id = tostring(key),
		key = primary.key,
		fileName = primary.fileName or fileName,
		localIdentifier = photo.localIdentifier,
		url = primary.url,
		format = primary.format or format,
		contentType = primary.contentType or contentType,
		mediaType = video and 'video' or 'image',
		variants = available,
	}
	if primaryRenditionSelected(settings, photo) then
		item.original = {
			key = tostring(key),
			url = publicUrl(settings, key),
			fileName = fileName,
			format = format,
			contentType = contentType,
		}
		if dimensions then
			item.original.width = tonumber(dimensions.width)
			item.original.height = tonumber(dimensions.height)
		end
	end
	for _, variant in ipairs(available) do
		if variant.id == 'small' then
			item.thumbnailKey = variant.key
			item.thumbnailUrl = variant.url
			break
		end
	end
	for _, field in ipairs({ 'title', 'caption', 'creator', 'copyright' }) do
		local value = (field == 'title' or field == 'caption') and formattedMetadataValue(photo, field)
			or metadataValue(photo, field)
		if type(value) == 'string' and value ~= '' then
			local target = field == 'caption' and 'description' or field
			item[target] = value
		end
	end
	local keywords = keywordValues(photo)
	if keywords then item.keywords = keywords end
	item.dateTaken = metadataValue(photo, 'dateTimeOriginalISO8601')
		or metadataValue(photo, 'dateTimeISO8601')
	local modifiedAt = nowIso8601()
	item.updatedAt = modifiedAt
	item.metadataUpdatedAt = modifiedAt
	if video then
		for _, field in ipairs({ 'duration', 'frameRate' }) do
			local value = metadataValue(photo, field)
			if type(value) == 'string' or type(value) == 'number' then item[field] = tostring(value) end
		end
	end
	return item
end

local function metadataWasChanged(old, new)
	for _, key in ipairs({ 'title', 'description', 'keywords', 'dateTaken', 'creator', 'copyright',
		'duration', 'frameRate' }) do
		local left, right = old[key], new[key]
		if type(left) == 'table' or type(right) == 'table' then
			if require('Json').encode(left) ~= require('Json').encode(right) then return true end
		elseif left ~= right then
			return true
		end
	end
	return false
end

local function manifestKey(prefix)
	return prefix == '' and 'gallery.json' or (prefix .. '/gallery.json')
end

local function readManifestPhotos(client, prefix)
	local response, err = client:getObject(manifestKey(prefix))
	if not response then
		if type(err) == 'table' and err.status == 404 then return {} end
		error(formatError(err))
	end
	local ok, manifest = pcall(function() return require('Json').decode(response.body) end)
	if not ok or type(manifest) ~= 'table' or type(manifest.photos) ~= 'table' then
		error('The S3 gallery manifest is invalid and cannot be safely updated')
	end
	return manifest.photos
end

local function readManifestPhotosForRebuild(client, prefix)
	-- The read includes an HTTP request, so use Lightroom's yield-safe pcall.
	local ok, photos = LrTasks.pcall(readManifestPhotos, client, prefix)
	if ok then return photos end
	if tostring(photos):find('The S3 gallery manifest is invalid and cannot be safely updated', 1, true) then
		return {}
	end
	error(photos)
end

local function manifestPhotos(client, prefix, publishedPhotos, settings, remoteIdSequence, omitIds, updates, updateOrder,
	setStage)
	if setStage then setStage('reading the current gallery manifest') end
	local existing = readManifestPhotos(client, prefix)
	local known, existingById, updateIdsByLocalIdentifier = {}, {}, {}
	if setStage then setStage('indexing existing manifest entries') end
	for _, photo in ipairs(existing) do
		if type(photo) == 'table' then
			local id = tostring(photo.id or '')
			known[id] = true
			existingById[id] = photo
		end
	end
	if setStage then setStage('indexing manifest updates') end
	for id, photo in pairs(updates or {}) do
		local idString = tostring(id)
		known[idString] = true
		if type(photo) == 'table' then
			local old = existingById[idString]
			if old and not metadataWasChanged(old, photo) then
				photo.metadataUpdatedAt = old.metadataUpdatedAt or old.updatedAt or photo.metadataUpdatedAt
			else
				photo.metadataUpdatedAt = photo.metadataUpdatedAt or photo.updatedAt or nowIso8601()
			end
			if photo.localIdentifier then
				updateIdsByLocalIdentifier[tostring(photo.localIdentifier)] = idString
			end
		end
	end
	local order = {}
	if setStage then setStage('matching Lightroom photos with manifest entries') end
	for _, publishedPhoto in ipairs(publishedPhotos) do
		if setStage then setStage('reading the Lightroom published-photo ID') end
		local publishedRemoteId = tostring(publishedPhoto:getRemoteId() or '')
		-- Lightroom may still include a deleted item in getPublishedPhotos().
		-- Do not dereference its photo object when this callback is removing it.
		if publishedRemoteId == '' or not (omitIds and omitIds[publishedRemoteId]) then
			if setStage then setStage('resolving the Lightroom photo object') end
			local photo = publishedPhoto:getPhoto()
			local remoteId
			if photo then
				if setStage then setStage('matching the photo local identifier') end
				remoteId = updateIdsByLocalIdentifier[tostring(photo.localIdentifier)]
			end
			remoteId = remoteId or publishedRemoteId
			if remoteId ~= '' and not (omitIds and omitIds[remoteId]) then
				order[#order + 1] = remoteId
				if not known[remoteId] and photo then
					if setStage then setStage('building a manifest entry for a published photo') end
					local fallback = manifestPhoto(photo, remoteId, settings, {})
					updates = updates or {}
					updateOrder = updateOrder or {}
					updates[remoteId] = fallback
					updateOrder[#updateOrder + 1] = remoteId
					known[remoteId] = true
				end
			end
		end
	end
	if setStage then setStage('merging the manifest photo list') end
	return require('GalleryManifest').mergePhotos(existing, updates, updateOrder,
		remoteIdSequence or order, omitIds)
end

local function writeManifest(client, settings, prefix, title, photos, remoteIdSequence, omitIds, updates, updateOrder,
	setStage)
	local items = manifestPhotos(client, prefix, photos, settings, remoteIdSequence, omitIds, updates, updateOrder,
		setStage)
	if #items == 0 then
		if setStage then setStage('removing an empty gallery manifest') end
		deleteObjectIfPresent(client, manifestKey(prefix))
		return nil
	end
	if setStage then setStage('encoding the gallery manifest') end
	local data = require('GalleryManifest').build(title or 'Published Photos', items)
	if setStage then setStage('uploading the gallery manifest') end
	local response, err = client:putObjectData(manifestKey(prefix), data, 'application/json; charset=utf-8')
	if not response then error(formatError(err)) end
	return publicUrl(settings, manifestKey(prefix))
end

local function writeManifestItems(client, settings, prefix, title, items)
	if #items == 0 then return nil end
	local data = require('GalleryManifest').build(title or 'Published Photos', items)
	local key = manifestKey(prefix)
	local response, err = client:putObjectData(key, data, 'application/json; charset=utf-8')
	if not response then error(formatError(err)) end
	return publicUrl(settings, key)
end

local function removeManifestPhotos(client, settings, prefix, title, omitIds, setStage)
	if setStage then setStage('reading the current gallery manifest') end
	local existing = readManifestPhotos(client, prefix)
	if setStage then setStage('removing deleted photo IDs from the manifest') end
	local items = require('GalleryManifest').mergePhotos(existing, nil, nil, nil, omitIds)
	if #items == 0 then
		if setStage then setStage('removing an empty gallery manifest') end
		deleteObjectIfPresent(client, manifestKey(prefix))
		return nil
	end
	if setStage then setStage('writing the updated gallery manifest') end
	return writeManifestItems(client, settings, prefix, title, items)
end

local function storageMatches(left, right)
	return left and right
		and left.endpoint and left.endpoint ~= ''
		and left.bucket and left.bucket ~= ''
		and left.accessKeyId and left.accessKeyId ~= ''
		and left.endpoint == right.endpoint
		and left.region == right.region
		and left.bucket == right.bucket
		and left.accessKeyId == right.accessKeyId
		and left.pathStyle == right.pathStyle
		and trimPrefix(left.objectPrefix) == trimPrefix(right.objectPrefix)
end

local function collectionChildren(item, settings, parentPrefix)
	local nodes = {}
	for _, set in ipairs(item:getChildCollectionSets() or {}) do
		local prefix = trimPrefix(set:getRemoteId())
		if prefix == '' then
			local parents = parentPrefix ~= '' and { { remoteCollectionId = parentPrefix } } or {}
			prefix = prefixFromHierarchy(settings, parents, set:getName())
		end
		nodes[#nodes + 1] = {
			id = tostring(set:getRemoteId() or prefix), name = set:getName(), type = 'collectionSet', prefix = prefix,
			children = collectionChildren(set, settings, prefix),
		}
	end
	for _, collection in ipairs(item:getChildCollections() or {}) do
		local info = collection:getCollectionInfoSummary()
		local prefix = collectionPrefix(settings, info)
		nodes[#nodes + 1] = {
			id = tostring(collection:getRemoteId() or prefix),
			name = collection:getName(),
			type = collection:isSmartCollection() and 'smartCollection' or 'collection',
			prefix = prefix,
			manifestKey = manifestKey(prefix),
			url = publicUrl(settings, manifestKey(prefix)),
		}
	end
	return nodes
end

local function writeCollectionIndex(client, settings, catalog)
	local prefix = trimPrefix(settings.objectPrefix)
	local collections = {}
	for _, service in ipairs(catalog:getPublishServices('com.mathieucarbou.lightroom-s3-publisher') or {}) do
		local serviceSettings = service:getPublishSettings()
		if storageMatches(settings, serviceSettings) then
			for _, set in ipairs(service:getChildCollectionSets() or {}) do
				local setPrefix = trimPrefix(set:getRemoteId())
				if setPrefix == '' then
					setPrefix = prefixFromHierarchy(settings, {}, set:getName())
				end
				collections[#collections + 1] = {
					id = tostring(set:getRemoteId() or setPrefix),
					name = set:getName(), type = 'collectionSet', prefix = setPrefix,
					children = collectionChildren(set, settings, setPrefix),
				}
			end
			for _, collection in ipairs(service:getChildCollections() or {}) do
				local info = collection:getCollectionInfoSummary()
				local collectionPath = collectionPrefix(settings, info)
				collections[#collections + 1] = {
					id = tostring(collection:getRemoteId() or collectionPath),
					name = collection:getName(),
					type = collection:isSmartCollection() and 'smartCollection' or 'collection',
					prefix = collectionPath,
					manifestKey = manifestKey(collectionPath),
					url = publicUrl(settings, manifestKey(collectionPath)),
				}
			end
		end
	end
	local key = prefix == '' and 'collections.json' or (prefix .. '/collections.json')
	local data = require('Json').encode {
		version = 1,
		updatedAt = nowIso8601(),
		collections = collections,
	}
	local response, err = client:putObjectData(key, data, 'application/json; charset=utf-8')
	if not response then error(formatError(err)) end
	return key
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

local function rewriteManifestAsset(asset, oldPrefix, newPrefix, settings)
	if type(asset) ~= 'table' then return end
	if asset.key then
		asset.key = replacePrefix(asset.key, oldPrefix, newPrefix) or asset.key
		asset.url = publicUrl(settings, asset.key)
	end
end

local function relocateManifestPhoto(photo, oldPrefix, newPrefix, settings)
	local relocated = require('Json').decode(require('Json').encode(photo))
	local oldId = tostring(relocated.id or '')
	if oldId ~= '' then relocated.id = replacePrefix(oldId, oldPrefix, newPrefix) or oldId end
	if relocated.key then
		relocated.key = replacePrefix(relocated.key, oldPrefix, newPrefix) or relocated.key
		relocated.url = publicUrl(settings, relocated.key)
	end
	if relocated.url and not relocated.key and relocated.id then relocated.url = publicUrl(settings, relocated.id) end
	rewriteManifestAsset(relocated.original, oldPrefix, newPrefix, settings)
	if relocated.thumbnailKey then
		relocated.thumbnailKey = replacePrefix(relocated.thumbnailKey, oldPrefix, newPrefix)
			or relocated.thumbnailKey
		relocated.thumbnailUrl = publicUrl(settings, relocated.thumbnailKey)
	end
	for _, variant in ipairs(relocated.variants or {}) do
		rewriteManifestAsset(variant, oldPrefix, newPrefix, settings)
	end
	return relocated
end

local function collectMovePlan(collection, oldPrefix, newPrefix, settings, client)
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

		local items, manifestById = {}, {}
		for _, manifestPhotoInfo in ipairs(readManifestPhotos(client, trimPrefix(oldId))) do
			manifestById[tostring(manifestPhotoInfo.id or '')] = manifestPhotoInfo
		end
		for _, photo in ipairs(item:getPublishedPhotos()) do
			local oldPhotoId = photo:getRemoteId()
			local newPhotoId = replacePrefix(oldPhotoId, oldPrefix, newPrefix)
			if oldPhotoId and not newPhotoId then
				error('Cannot move the S3 gallery because a published photo is outside its gallery prefix')
			end
			if oldPhotoId and newPhotoId then
				local existingPhoto = manifestById[tostring(oldPhotoId)]
				if existingPhoto then
					items[#items + 1] = relocateManifestPhoto(existingPhoto, oldPrefix, newPrefix, settings)
				else
					local asset = photo:getPhoto()
					items[#items + 1] = manifestPhoto(asset, newPhotoId, settings,
						variantDescriptors(asset, newPhotoId, settings))
				end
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
	catalog:withWriteAccessDo('Update S3 collection paths', function()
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
	end)
end

local function cleanupMoveTargets(client, targetKeys)
	local failures = 0
	for key in pairs(targetKeys) do
			local ok = LrTasks.pcall(deleteObjectIfPresent, client, key)
		if not ok then failures = failures + 1 end
	end
	return failures
end

local function collectionManifestForObject(objectKey, manifests)
	local match
	for _, manifest in ipairs(manifests) do
		local prefix = trimPrefix(manifest.prefix)
		local manifestObjectKey = prefix == '' and 'gallery.json' or prefix .. '/gallery.json'
		if objectKey == manifestObjectKey or objectKey:sub(1, #prefix + 1) == prefix .. '/' then
			if not match or #prefix > #match then match = prefix end
		end
	end
	return match
end

local function movePrefix(settings, info, progress)
	local function report(caption, portion)
		if progress then
			progress:setCaption(caption)
			if portion then progress:setPortionComplete(portion, 5) end
		end
	end
	local oldPrefix = trimPrefix(info.remoteId)
	if oldPrefix == '' then return end
	local newPrefix = prefixFromHierarchy(settings, info.parents, info.name)
	if newPrefix == oldPrefix then return end
	if replacePrefix(newPrefix, oldPrefix, newPrefix) then
		error('A gallery cannot be moved inside its own S3 prefix')
	end
	report('Listing source gallery', 1)
	local client = require('ExportServiceProviderClient').new(settings)
	local listing, err = client:listObjectsAll(oldPrefix .. '/')
	if not listing then error(formatError(err)) end
	local sourceKeys, targetKeys, cleanupTargets = {}, {}, {}
	for _, object in ipairs(listing.objects) do sourceKeys[object.key] = true end
	report('Checking destination', 2)
	local targetListing, targetErr = client:listObjectsAll(newPrefix .. '/')
	if not targetListing then error(formatError(targetErr)) end
	for _, object in ipairs(targetListing.objects) do targetKeys[object.key] = true end
	local plan = collectMovePlan(info.publishedCollection, oldPrefix, newPrefix, settings, client)
	local reusableTargetManifests = {}
	for _, manifest in ipairs(plan.manifests) do
		local manifestKey = manifest.prefix == '' and 'gallery.json' or (manifest.prefix .. '/gallery.json')
		if targetKeys[manifestKey] then
			local existingPhotos = readManifestPhotos(client, manifest.prefix)
			if not require('GalleryManifest').sameGallery(existingPhotos, manifest.photos) then
				error('Cannot move the S3 gallery because destination manifest belongs to a different gallery: '
					.. manifestKey)
			end
			reusableTargetManifests[trimPrefix(manifest.prefix)] = true
		end
	end
	local keyMoves = {}
	for _, object in ipairs(listing.objects) do
		local targetKey = replacePrefix(object.key, oldPrefix, newPrefix)
		if not targetKey then error('S3 returned an object outside the gallery prefix') end
		if targetKey ~= object.key and sourceKeys[targetKey] then
			error('Cannot move the S3 gallery because destination overlaps a source object: ' .. targetKey)
		end
		if targetKey ~= object.key and targetKeys[targetKey] then
			local manifestPrefix = collectionManifestForObject(targetKey, plan.manifests)
			if not manifestPrefix or not reusableTargetManifests[manifestPrefix] then
				error('Cannot move the S3 gallery because destination object already exists: ' .. targetKey)
			end
		end
		keyMoves[#keyMoves + 1] = { source = object.key, target = targetKey }
	end
	local plannedTargetKeys = {}
	for _, move in ipairs(keyMoves) do plannedTargetKeys[move.target] = true end
	for _, manifest in ipairs(plan.manifests) do
		local manifestKey = manifest.prefix == '' and 'gallery.json' or (manifest.prefix .. '/gallery.json')
		if sourceKeys[manifestKey] then
			error('Cannot move the S3 gallery because destination overlaps a source object: ' .. manifestKey)
		end
		plannedTargetKeys[manifestKey] = true
		if not targetKeys[manifestKey] then keyMoves[#keyMoves + 1] = { source = nil, target = manifestKey } end
	end
	local staleTargetObjects = {}
	for _, object in ipairs(targetListing.objects) do
		if not plannedTargetKeys[object.key] then
			local manifestPrefix = collectionManifestForObject(object.key, plan.manifests)
			if manifestPrefix and reusableTargetManifests[manifestPrefix] then
				staleTargetObjects[#staleTargetObjects + 1] = object.key
			else
				error('Cannot move the S3 gallery because destination contains an unrelated object: ' .. object.key)
			end
		end
	end
	local ok, failure = LrTasks.pcall(function()
		report('Copying gallery files', 3)
		for _, move in ipairs(keyMoves) do
			if move.source then
				if move.target ~= move.source and not targetKeys[move.target] then
					cleanupTargets[move.target] = true
				end
				local response, copyErr = client:copyObject(move.source, move.target)
				if not response then error(formatError(copyErr)) end
			end
		end
		report('Updating gallery manifests', 4)
		for _, manifest in ipairs(plan.manifests) do
			local manifestKey = manifest.prefix .. '/gallery.json'
			if not sourceKeys[manifestKey] then cleanupTargets[manifestKey] = true end
			writeManifestItems(client, settings, manifest.prefix, manifest.title, manifest.photos)
		end
		report('Updating Lightroom paths', 5)
		updateDescendantIds(info.publishedCollection, plan, settings)
	end)
	if not ok then
		local cleanupFailures = cleanupMoveTargets(client, cleanupTargets)
		if cleanupFailures > 0 then
			error(tostring(failure) .. '; cleanup of the copied S3 gallery objects also failed')
		end
		error(failure)
	end
	report('Cleaning up previous gallery location', 5)
	local deleteFailures = 0
	for _, key in ipairs(staleTargetObjects) do
		if not LrTasks.pcall(deleteObjectIfPresent, client, key) then deleteFailures = deleteFailures + 1 end
	end
	for _, object in ipairs(listing.objects) do
			local ok = LrTasks.pcall(deleteObjectIfPresent, client, object.key)
		if not ok then deleteFailures = deleteFailures + 1 end
	end
	if deleteFailures > 0 then
		LrDialogs.message('Gallery moved with cleanup warnings',
			'The new S3 gallery is active, but some objects remain under the previous prefix. Check S3 permissions and remove the old objects when safe.',
			'warning')
	end
	writeCollectionIndex(client, settings, info.publishedCollection.catalog)
end

local moveTasks = {}
local moveSettingKeys = {
	'provider', 'endpoint', 'region', 'bucket', 'accessKeyId', 'secretAccessKey', 'sessionToken',
	'objectPrefix', 'publicBaseUrl', 'pathStyle', 'includeMetadata',
}

local function startBackgroundMove(settings, info, action)
	local oldPrefix = trimPrefix(info.remoteId)
	local newPrefix = prefixFromHierarchy(settings, info.parents, info.name)
	local key = oldPrefix .. '\0' .. newPrefix
	if moveTasks[key] then
		LrDialogs.message('S3 gallery move already running',
			'This gallery rename or move is already being processed in the background.')
		return
	end
	local snapshot = {}
	for _, setting in ipairs(moveSettingKeys) do snapshot[setting] = settings[setting] end
	moveTasks[key] = true
	local title = action == 'rename' and 'Renaming S3 gallery' or 'Moving S3 gallery'
	local progress = LrProgressScope { title = title, caption = 'Waiting in background queue' }
	progress:setCancelable(false)
	LrTasks.startAsyncTask(function()
		local ok, failure = LrTasks.pcall(function()
			movePrefix(snapshot, info, progress)
		end)
		progress:done()
		moveTasks[key] = nil
		if not ok then
			LrDialogs.message('S3 gallery move failed', tostring(failure))
		end
	end, 'S3 Publisher gallery move')
end

local function publishedCollections(service)
	local result = {}
	local function visit(container)
		for _, collection in ipairs(container:getChildCollections() or {}) do
			result[#result + 1] = collection
		end
		for _, set in ipairs(container:getChildCollectionSets() or {}) do visit(set) end
	end
	visit(service)
	return result
end

local function currentPublishedPhotos(collection)
	local memberIds = {}
	for _, photo in ipairs(collection:getPhotos() or {}) do
		memberIds[tostring(photo.localIdentifier)] = true
	end
	local result = {}
	for _, publishedPhoto in ipairs(collection:getPublishedPhotos() or {}) do
		local photo = publishedPhoto:getPhoto()
		if not collection.getPhotos or memberIds[tostring(photo.localIdentifier)] then
			result[#result + 1] = publishedPhoto
		end
	end
	return result
end

local function validateVariantSelection(service, settings)
	if not originalVariantSelected(settings) and #VariantPresets.selected(settings) == 0 then
		for _, collection in ipairs(publishedCollections(service)) do
			for _, publishedPhoto in ipairs(currentPublishedPhotos(collection)) do
				if not isVideo(publishedPhoto:getPhoto()) then
					error('Select Original or at least one JPEG variant for published photos')
				end
			end
		end
	end
end

local function refreshedManifestPhoto(photo, remoteId, settings, old)
	local item = manifestPhoto(photo, remoteId, settings, old and old.variants or {})
	if old then
		if not metadataWasChanged(old, item) then
			item.updatedAt = old.updatedAt or item.updatedAt
			item.metadataUpdatedAt = old.metadataUpdatedAt or old.updatedAt or item.metadataUpdatedAt
		end
	end
	return item
end

local function updateServiceManifests(client, settings, service, reportProgress, collectionsOverride, updateIndex)
	local collections = collectionsOverride or publishedCollections(service)
	local summary = { collections = #collections, photos = 0, titles = 0, descriptions = 0, keywords = 0, dates = 0 }
	for _, collection in ipairs(collections) do
		local info = collection:getCollectionInfoSummary()
		local prefix = collectionPrefix(settings, info)
		local existing = {}
		for _, photo in ipairs(readManifestPhotosForRebuild(client, prefix)) do
			existing[tostring(photo.id or '')] = photo
		end
		local photos = {}
		for _, publishedPhoto in ipairs(currentPublishedPhotos(collection)) do
			local photo = publishedPhoto:getPhoto()
			if reportProgress then
				reportProgress(collection:getName() .. ' — ' .. tostring(photo:getFormattedMetadata('fileName') or 'photo'), false)
			end
			local remoteId = tostring(publishedPhoto:getRemoteId() or '')
			if remoteId ~= '' then
				local item = refreshedManifestPhoto(photo, remoteId, settings, existing[remoteId])
				setVariantAliases(item, availableVariantDescriptors(client, photo, remoteId, settings))
				if existing[remoteId]
					and require('Json').encode(existing[remoteId].variants or {}) ~= require('Json').encode(item.variants or {}) then
					item.updatedAt = nowIso8601()
				end
				summary.photos = summary.photos + 1
				if item.title then summary.titles = summary.titles + 1 end
				if item.description then summary.descriptions = summary.descriptions + 1 end
				if item.keywords and #item.keywords > 0 then summary.keywords = summary.keywords + 1 end
				if item.dateTaken then summary.dates = summary.dates + 1 end
				photos[#photos + 1] = item
			end
			if reportProgress then reportProgress(collection:getName() .. ' — photo complete') end
		end
		writeManifestItems(client, settings, prefix, collection:getName(), photos)
		if reportProgress then reportProgress('Writing gallery.json — ' .. collection:getName()) end
	end
	if updateIndex then
		writeCollectionIndex(client, settings, service.catalog)
		if reportProgress then reportProgress('Writing collections.json') end
	end
	return summary
end

local function uploadMissingPrimaryFile(client, settings, photo, path, key)
	local attributes = LrFileUtils.fileAttributes(path)
	local size = attributes and attributes.fileSize
	if not size then error('Lightroom did not provide the missing photo file size') end
	local metadata = settings.includeMetadata ~= false and photoMetadata(photo) or {}
	local response, err = client:putObject(key, path, size, metadata, MimeTypes.forFileName(path))
	if not response then error(formatError(err)) end
	return key
end

local function renderMissingPrimary(client, settings, photo, key, collectionInfo, uploadPrimary)
	if isVideo(photo) then
		local sourcePath = metadataValue(photo, 'path')
		if type(sourcePath) ~= 'string' or sourcePath == '' then
			error('Lightroom did not provide the source path for this missing video')
		end
		key = key or objectKey(settings, collectionInfo, photo.localIdentifier,
			LrPathUtils.leafName(sourcePath))
		if uploadPrimary ~= false then uploadMissingPrimaryFile(client, settings, photo, sourcePath, key) end
		return key
	end
	local exportSettings = {}
	for name, value in pairs(settings) do
		if type(name) == 'string' and name:sub(1, 3) == 'LR_' then exportSettings[name] = value end
	end
	exportSettings.LR_format = exportSettings.LR_format or 'ORIGINAL'
	exportSettings.LR_export_destinationType = 'tempFolder'
	exportSettings.LR_export_destinationPathPrefix = LrPathUtils.getStandardFilePath('temp')
	exportSettings.LR_reimportExportedPhoto = false
	local session = LrExportSession { photosToExport = { photo }, exportSettings = exportSettings }
	session:doExportOnCurrentTask()
	local rendered = false
	for _, rendition in session:renditions() do
		rendered = true
		local success, path = rendition:waitForRender()
		if not success then error('Lightroom could not render a missing S3 photo: ' .. tostring(path)) end
		key = key or objectKey(settings, collectionInfo, photo.localIdentifier,
			LrPathUtils.leafName(path))
		local ok, failure = true, nil
		if uploadPrimary ~= false then
			ok, failure = LrTasks.pcall(uploadMissingPrimaryFile,
				client, settings, photo, path, key)
		end
		LrFileUtils.delete(path)
		if not ok then error(failure) end
	end
	if not rendered then error('Lightroom did not create the missing photo rendition') end
	return key
end

local function restoreMissingPhoto(client, settings, photo, key, collectionInfo)
	if primaryRenditionSelected(settings, photo) then
		key = renderMissingPrimary(client, settings, photo, key, collectionInfo, true)
	elseif not key or key == '' then
		key = renderMissingPrimary(client, settings, photo, nil, collectionInfo, false)
	else
		deleteObjectIfPresent(client, key)
	end
	local metadata = settings.includeMetadata ~= false and photoMetadata(photo) or {}
	if not isVideo(photo) and not originalVariantSelected(settings) and #VariantPresets.selected(settings) == 0 then
		error('Select Original or at least one JPEG variant for published photos')
	end
	renderAndUploadVariants(photo, settings, key, client, metadata, function() end)
	removeUnselectedVariants(client, key, isVideo(photo) and {} or VariantPresets.selected(settings))
	return key
end

function PublishServiceProvider.runMaintenance(action, currentSettings, taskProgress, targetItem)
	if type(currentSettings) ~= 'table' or not currentSettings.endpoint or currentSettings.endpoint == '' then
		LrDialogs.message('S3 settings unavailable',
			'Reopen the publish service settings, enter the S3 endpoint and bucket, then click the maintenance action again.')
		return
	end
	local catalog = LrApplication.activeCatalog()
	local services = catalog:getPublishServices('com.mathieucarbou.lightroom-s3-publisher') or {}
	local targetPrefix
	if targetItem then
		if targetItem.getCollectionInfoSummary then
			targetPrefix = collectionPrefix(currentSettings, targetItem:getCollectionInfoSummary())
		else
			local info = targetItem:getCollectionSetInfoSummary()
			targetPrefix = trimPrefix(info.remoteId)
			if targetPrefix == '' then targetPrefix = prefixFromHierarchy(currentSettings, info.parents, info.name) end
		end
	end
	local matched = {}
	for _, service in ipairs(services) do
		local serviceSettings = service:getPublishSettings()
		if storageMatches(currentSettings, serviceSettings)
			and (not targetItem or targetItem:getService() == service) then
			matched[#matched + 1] = { service = service, settings = serviceSettings }
		end
	end
	local function serviceCollections(service)
		local all = publishedCollections(service)
		if not targetItem then return all end
		if targetItem.getCollectionInfoSummary then return { targetItem } end
		local result = {}
		for _, collection in ipairs(all) do
			local prefix = collectionPrefix(currentSettings, collection:getCollectionInfoSummary())
			if prefix == targetPrefix or prefix:sub(1, #targetPrefix + 1) == targetPrefix .. '/' then
				result[#result + 1] = collection
			end
		end
		return result
	end
	if #matched == 0 then
		LrDialogs.message('No matching S3 publish service',
			'Save this publish service configuration before running its maintenance actions.')
		return
	end
	if action == 'sync' and #matched > 1 then
		LrDialogs.message('Cannot safely sync shared S3 settings',
			'Multiple publish services use this same bucket and object prefix. Give each service a distinct object prefix before running Sync all.')
		return
	end
	local progressTotal, progressDone = #matched, 0
	for _, entry in ipairs(matched) do
		for _, collection in ipairs(serviceCollections(entry.service)) do
			progressTotal = progressTotal + 1
			for _, _ in ipairs(currentPublishedPhotos(collection)) do progressTotal = progressTotal + 1 end
		end
	end
	local function reportProgress(caption, advance)
		if advance ~= false then progressDone = progressDone + 1 end
		if taskProgress and taskProgress.onProgress then
			taskProgress.onProgress(caption, progressDone, math.max(progressTotal, progressDone))
		end
	end
	if taskProgress and taskProgress.onProgress then
		taskProgress.onProgress('Starting ' .. tostring(action) .. '…', 0, math.max(progressTotal, 1))
	end
	local metadataSummary = { collections = 0, photos = 0, titles = 0, descriptions = 0, keywords = 0, dates = 0 }
	for _, entry in ipairs(matched) do
		local settings = {}
		for key, value in pairs(entry.settings) do settings[key] = value end
		for _, key in ipairs({ 'provider', 'endpoint', 'region', 'bucket', 'accessKeyId', 'secretAccessKey',
			'sessionToken', 'objectPrefix', 'publicBaseUrl', 'pathStyle', 'includeMetadata', 'variantOriginal', 'variantSmall',
			'variantHD', 'variantFHD', 'variant2K', 'variant4K', 'variant8K', 'variantJpegQuality' }) do
			if currentSettings[key] ~= nil then settings[key] = currentSettings[key] end
		end
		validateVariantSelection(entry.service, settings)
		local client = require('ExportServiceProviderClient').new(settings)
		if action == 'metadata' then
			local result = updateServiceManifests(client, settings, entry.service, reportProgress,
				serviceCollections(entry.service), not targetItem)
			for key, value in pairs(result) do metadataSummary[key] = metadataSummary[key] + value end
		elseif action == 'variants' then
			for _, collection in ipairs(serviceCollections(entry.service)) do
				local info = collection:getCollectionInfoSummary()
				local updates, order, existing = {}, {}, {}
				local oldPhotos = readManifestPhotosForRebuild(client, collectionPrefix(settings, info))
				for _, item in ipairs(oldPhotos) do existing[tostring(item.id or '')] = item end
				for _, publishedPhoto in ipairs(currentPublishedPhotos(collection)) do
					local photo = publishedPhoto:getPhoto()
					local fileName = tostring(photo:getFormattedMetadata('fileName') or 'photo')
					reportProgress(collection:getName() .. ' — ' .. fileName, false)
					local key = tostring(publishedPhoto:getRemoteId() or '')
					if key ~= '' then
						if primaryRenditionSelected(settings, photo) then
							local head, headErr = client:headObject(key)
							if not head then
								if type(headErr) == 'table' and headErr.status == 404 then
									restoreMissingPhoto(client, settings, photo, key, info)
								else error(formatError(headErr)) end
							end
						else
							deleteObjectIfPresent(client, key)
						end
						local missing = {}
						if not isVideo(photo) then
							local listing, listErr = client:listObjectsAll(variantsPrefix(key))
							if not listing then error(formatError(listErr)) end
							local present = {}
							for _, object in ipairs(listing.objects) do present[object.key] = true end
							for _, preset in ipairs(VariantPresets.selected(settings)) do
								if not present[variantKey(key, preset.id)] then missing[#missing + 1] = preset end
							end
							if #missing > 0 then
								renderAndUploadVariants(photo, settings, key, client,
									photoMetadata(photo), function() end, missing)
							end
						end
						removeUnselectedVariants(client, key,
							isVideo(photo) and {} or VariantPresets.selected(settings))
						local variants = availableVariantDescriptors(client, photo, key, settings)
						local item = refreshedManifestPhoto(photo, key, settings, existing[key])
						setVariantAliases(item, variants)
						local oldVariants = existing[key] and existing[key].variants or {}
						if require('Json').encode(oldVariants) ~= require('Json').encode(variants) then
							item.updatedAt = nowIso8601()
						end
						updates[key] = item
						order[#order + 1] = key
					end
					reportProgress(collection:getName() .. ' — ' .. fileName)
				end
				local items = require('GalleryManifest').mergePhotos(oldPhotos, updates, order)
				writeManifestItems(client, settings, collectionPrefix(settings, info), collection:getName(), items)
				reportProgress('Writing gallery.json — ' .. collection:getName())
			end
			if not targetItem then
				writeCollectionIndex(client, settings, catalog)
				reportProgress('Writing collections.json')
			end
		elseif action == 'sync' then
			local keep, photoPrefixes = {}, {}
			local scope = targetPrefix or trimPrefix(settings.objectPrefix)
			for _, collection in ipairs(serviceCollections(entry.service)) do
				local info = collection:getCollectionInfoSummary()
				local prefix = collectionPrefix(settings, info)
				local oldPhotos = readManifestPhotosForRebuild(client, prefix)
				local oldById = {}
				for _, item in ipairs(oldPhotos) do oldById[tostring(item.id or '')] = item end
				local manifestItems = {}
				local remoteIdRepairs = {}
				for _, publishedPhoto in ipairs(currentPublishedPhotos(collection)) do
					local photo = publishedPhoto:getPhoto()
					local fileName = tostring(photo:getFormattedMetadata('fileName') or 'photo')
					reportProgress(collection:getName() .. ' — ' .. fileName, false)
					local key = tostring(publishedPhoto:getRemoteId() or '')
					local restored = false
					if key == '' then
						key = restoreMissingPhoto(client, settings, photo, nil, info)
						restored = true
					remoteIdRepairs[#remoteIdRepairs + 1] = {
						publishedPhoto = publishedPhoto, photo = photo, key = key,
					}
					end
					if key ~= '' then
						if primaryRenditionSelected(settings, photo) then
							keep[key] = true
						else
							deleteObjectIfPresent(client, key)
						end
						photoPrefixes[#photoPrefixes + 1] = variantsPrefix(key)
						if isVideo(photo) then
							deleteObjectIfPresent(client, thumbnailKey(key))
						else
							keep[thumbnailKey(key)] = true
						end
						if primaryRenditionSelected(settings, photo) then
							local head, headErr = client:headObject(key)
							if not head and not restored then
								if type(headErr) == 'table' and headErr.status == 404 then
									restoreMissingPhoto(client, settings, photo, key, info)
								else error(formatError(headErr)) end
							elseif not head then
								error(formatError(headErr))
							end
						end
						if not isVideo(photo) then
							local listing, listErr = client:listObjectsAll(variantsPrefix(key))
							if not listing then error(formatError(listErr)) end
							local present, missing = {}, {}
							for _, object in ipairs(listing.objects) do present[object.key] = true end
							local selectedVariants = VariantPresets.selected(settings)
							for _, preset in ipairs(selectedVariants) do
								if not present[variantKey(key, preset.id)] then missing[#missing + 1] = preset end
							end
							if #missing > 0 then
								local metadata = settings.includeMetadata ~= false and photoMetadata(photo) or {}
								renderAndUploadVariants(photo, settings, key, client, metadata,
									function() reportProgress(collection:getName() .. ' — restoring a missing variant') end,
									missing)
							end
					end
						-- A one-way replication must also remove stale renditions, including
						-- all JPEG variants when the published item is a video.
						removeUnselectedVariants(client, key,
							isVideo(photo) and {} or VariantPresets.selected(settings))
						local old = oldById[key]
						local item = refreshedManifestPhoto(photo, key, settings, old)
						setVariantAliases(item, availableVariantDescriptors(client, photo, key, settings))
						if old and require('Json').encode(old.variants or {}) ~= require('Json').encode(item.variants or {}) then
							item.updatedAt = nowIso8601()
						end
						manifestItems[#manifestItems + 1] = item
					end
					reportProgress(collection:getName() .. ' — ' .. fileName)
				end
				if #remoteIdRepairs > 0 then
					catalog:withWriteAccessDo('Record recovered S3 photo IDs', function()
						for _, repair in ipairs(remoteIdRepairs) do
							repair.publishedPhoto:setRemoteId(repair.key)
						local url = publicUrl(settings, preferredPhotoObjectKey(settings, repair.key, repair.photo))
							if url then repair.publishedPhoto:setRemoteUrl(url) end
						end
					end)
				end
				if #manifestItems > 0 then keep[manifestKey(prefix)] = true end
				writeManifestItems(client, settings, prefix, collection:getName(), manifestItems)
				reportProgress('Writing gallery.json — ' .. collection:getName())
			end
			if not targetItem then
				local rootKey = scope == '' and 'collections.json' or scope .. '/collections.json'
				writeCollectionIndex(client, settings, catalog)
				reportProgress('Writing collections.json')
				keep[rootKey] = true
			end
			local listing, err = client:listObjectsAll(scope)
			if not listing then error(formatError(err)) end
			local stale = {}
			for _, object in ipairs(listing.objects) do
				local inScope = scope == '' or object.key == scope
					or object.key:sub(1, #scope + 1) == scope .. '/'
				if inScope then
					local preserve = keep[object.key]
					if not preserve then
						for _, variantsPath in ipairs(photoPrefixes) do
							if object.key:sub(1, #variantsPath) == variantsPath then preserve = true break end
						end
					end
					if not preserve then stale[#stale + 1] = object.key end
				end
			end
			progressTotal = progressTotal + #stale
			if taskProgress and taskProgress.onProgress then
				taskProgress.onProgress('Checking for untracked S3 files', progressDone, math.max(progressTotal, 1))
			end
			if #stale > 0 and LrDialogs.confirm('Remove S3 items not present in Lightroom?',
				'This will delete ' .. #stale .. ' object(s) under the '
				.. (targetItem and 'selected gallery/folder prefix "' or 'configured prefix "')
					.. (scope ~= '' and scope or '(bucket root)')
					.. '". Existing published files that are still in Lightroom will be kept.',
				'Delete', 'Cancel') ~= 'ok' then
				return
			end
			for _, key in ipairs(stale) do
				deleteObjectIfPresent(client, key)
				reportProgress('Removing untracked file — ' .. key)
			end
		end
	end
	LrDialogs.message('S3 maintenance complete', action == 'metadata' and string.format(
		'Gallery metadata and the collection index were rebuilt. Scanned %d photos in %d collections; found titles for %d, descriptions for %d, keywords for %d, and capture dates for %d.',
		metadataSummary.photos, metadataSummary.collections, metadataSummary.titles, metadataSummary.descriptions,
		metadataSummary.keywords, metadataSummary.dates)
		or action == 'variants' and 'Selected variants were reconciled.'
		or 'S3 objects and gallery manifests now match Lightroom.')
end

local function processRenderedPhotos(functionContext, exportContext)
	local settings = exportContext.propertyTable
	local client = require('ExportServiceProviderClient').new(settings)
	local session = exportContext.exportSession
	local count = session:countRenditions()
	local selectedVariants = VariantPresets.selected(settings)
	local includeOriginal = originalVariantSelected(settings)
	local videoCount, imageCount = 0, 0
	for _, rendition in session:renditions() do
		if isVideo(rendition.photo) then
			videoCount = videoCount + 1
			rendition:skipRender()
		else
			imageCount = imageCount + 1
		end
	end
	if imageCount > 0 and not includeOriginal and #selectedVariants == 0 then
		error('Select Original or at least one JPEG variant for images')
	end
	local progressTotal = videoCount + imageCount * ((includeOriginal and 1 or 0) + #selectedVariants)
	local progressDone = 0
	local progress = exportContext:configureProgress {
		title = count == 1 and 'Publishing rendition to S3'
			or ('Publishing renditions for ' .. count .. ' photos to S3'),
	}
	local info = exportContext.publishedCollectionInfo
	if info then ensureParentSetRemoteIds(settings, exportContext.publishedCollection) end
	local prefix = collectionPrefix(settings, info)
	local includeMetadata = settings.includeMetadata ~= false
	local function stepProgress()
		progressDone = progressDone + 1
		progress:setPortionComplete(progressDone, progressTotal)
	end
	local manifestUpdates, manifestUpdateOrder, manifestOmitIds = {}, {}, {}
	local metadataFallbackCount = 0
	local function rememberForManifest(photo, key, variants)
		key = tostring(key or '')
		if key == '' then return end
		if not manifestUpdates[key] then manifestUpdateOrder[#manifestUpdateOrder + 1] = key end
		manifestUpdates[key] = manifestPhoto(photo, key, settings, variants)
	end

	-- Lightroom skips rendering videos; the processing loop below copies their source.
	for index, rendition in exportContext:renditions { stopIfCanceled = true } do
		if progress:isCanceled() then break end
		if rendition.wasSkipped and not isVideo(rendition.photo) then
			if rendition.publishedPhotoId then
				rendition:recordPublishedPhotoId(rendition.publishedPhotoId)
			else
				-- A new photo should never silently disappear from the publish run.
				-- Recover it through the same export path used by Sync all if Lightroom
				-- skipped the first rendition.
				local key = restoreMissingPhoto(client, settings, rendition.photo, nil, info)
				rendition:recordPublishedPhotoId(key)
				local url = publicUrl(settings, preferredPhotoObjectKey(settings, key, rendition.photo))
				if url then rendition:recordPublishedPhotoUrl(url) end
				local available = availableVariantDescriptors(client, rendition.photo, key, settings)
				rememberForManifest(rendition.photo, key, available)
			end
			for _ = 1, (includeOriginal and 1 or 0) + #selectedVariants do stepProgress() end
		else
			local video = isVideo(rendition.photo)
			local success, renderedPath
			if video then
				-- Lightroom's video export is a straight copy of the imported source.
				-- Avoid asking the photo renderer to render a video; that returns
				-- "This file is a video" on some Lightroom versions.
				renderedPath = metadataValue(rendition.photo, 'path')
				success = type(renderedPath) == 'string' and renderedPath ~= ''
				if not success then renderedPath = 'Lightroom did not provide the source path for this video' end
			else
				success, renderedPath = rendition:waitForRender()
			end
			if progress:isCanceled() then
				if success and renderedPath and not video then LrFileUtils.delete(renderedPath) end
				break
			end
			if not success then
				error('Could not obtain the file for S3 publication: ' .. tostring(renderedPath))
			end
			local oldKey = tostring(rendition.publishedPhotoId or '')
			local targetKey = objectKey(settings, info,
				rendition.photo.localIdentifier, LrPathUtils.leafName(renderedPath))
			local variants
			local ok, failure = LrTasks.pcall(function()
				local attributes = LrFileUtils.fileAttributes(renderedPath)
				local size = attributes and attributes.fileSize
				if not size then error('Lightroom did not provide the rendered photo file size') end
				local metadata = includeMetadata and photoMetadata(rendition.photo) or {}
				local contentType = MimeTypes.forFileName(renderedPath)
				if primaryRenditionSelected(settings, rendition.photo) then
					local response, err = client:putObject(targetKey, renderedPath, size, metadata, contentType)
					if not response then error(formatError(err)) end
					if response.metadataHeadersOmitted then metadataFallbackCount = metadataFallbackCount + 1 end
					stepProgress()
				else
					deleteObjectIfPresent(client, targetKey)
				end
				variants = renderAndUploadVariants(rendition.photo, settings, targetKey,
					client, metadata, stepProgress)
				removeUnselectedVariants(client, targetKey, video and {} or selectedVariants)
				if oldKey ~= '' and oldKey ~= targetKey then
					manifestOmitIds[oldKey] = true
					if variantsPrefix(oldKey) == variantsPrefix(targetKey) then
						deleteObjectIfPresent(client, oldKey)
					else
						deletePhotoObjects(client, oldKey)
					end
				end
			end)
			if not video then LrFileUtils.delete(renderedPath) end
			if not ok then error(failure) end
			rendition:recordPublishedPhotoId(targetKey)
			local url = publicUrl(settings, preferredPhotoObjectKey(settings, targetKey, rendition.photo))
			if url then rendition:recordPublishedPhotoUrl(url) end
			rememberForManifest(rendition.photo, targetKey, variants)
		end
	end

	if info then
		if prefix ~= '' then session:recordRemoteCollectionId(prefix) end
		local collection = exportContext.publishedCollection
		local photos = collection and collection:getPublishedPhotos() or {}
		local manifestUrl = writeManifest(client, settings, prefix, info.name, photos,
			nil, manifestOmitIds, manifestUpdates, manifestUpdateOrder)
		if manifestUrl then session:recordRemoteCollectionUrl(manifestUrl) end
		writeCollectionIndex(client, settings, collection.catalog)
	end
	progress:done()
	if metadataFallbackCount > 0 then
		LrDialogs.message('Published with metadata fallback', string.format(
			'R2 rejected object metadata headers for %d photo(s). Their metadata is still included in gallery.json.',
			metadataFallbackCount))
	end
end

PublishServiceProvider.processRenderedPhotos = loggedCallback(
	'Publish or republish collection photos', processRenderedPhotos)

local function deletePhotosFromPublishedCollection(settings, remoteIds, deletedCallback, localCollectionId, setStage)
	setStage('creating the S3 client')
	local client = require('ExportServiceProviderClient').new(settings)
	local deletedIds = {}
	setStage('looking up the Lightroom collection')
	local collection = LrApplication.activeCatalog():getPublishedCollectionByLocalIdentifier(localCollectionId)
	local collectionInfo = collection and collection:getCollectionInfoSummary()
	local prefix = ''
	if collectionInfo and collectionInfo.isDefaultCollection then
		prefix = trimPrefix(settings.objectPrefix)
	elseif collectionInfo then
		prefix = trimPrefix(collectionInfo.remoteId or collection:getRemoteId())
	end
	for _, remoteId in ipairs(remoteIds) do
		setStage('deleting remote photo ' .. tostring(remoteId))
		deletePhotoObjects(client, tostring(remoteId))
		deletedIds[tostring(remoteId)] = true
		if collection then
			setStage('updating the gallery manifest')
			removeManifestPhotos(client, settings, prefix, collection:getName(), deletedIds, setStage)
			setStage('updating the collection index')
			writeCollectionIndex(client, settings, LrApplication.activeCatalog())
		end
		setStage('confirming deletion to Lightroom')
		deletedCallback(remoteId)
	end
end

PublishServiceProvider.deletePhotosFromPublishedCollection = loggedCallback(
	'Delete photos from published collection', deletePhotosFromPublishedCollection)

function PublishServiceProvider.deletePublishedCollection(settings, info)
	local prefix = trimPrefix(info.remoteId)
	if prefix == '' then return end
	local deleted, err = require('ExportServiceProviderClient').new(settings):deletePrefix(prefix .. '/')
	if not deleted then error(formatError(err)) end
	local catalog = LrApplication.activeCatalog()
	writeCollectionIndex(require('ExportServiceProviderClient').new(settings), settings, catalog)
end

function PublishServiceProvider.renamePublishedCollection(settings, info)
	startBackgroundMove(settings, info, 'rename')
end

function PublishServiceProvider.reparentPublishedCollection(settings, info)
	startBackgroundMove(settings, info, 'move')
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
	writeCollectionIndex(client, settings, LrApplication.activeCatalog())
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
PublishServiceProvider.titleForPublishedCollectionSet = 'Folder'
PublishServiceProvider.titleForPublishedCollectionSet_standalone = 'Folder'
PublishServiceProvider.titleForPublishedSmartCollection = 'Smart Gallery'
PublishServiceProvider.titleForPublishedSmartCollection_standalone = 'Smart Gallery'

return PublishServiceProvider
