local PublicationPaths = {}

local function safeSegment(value)
	value = tostring(value or ''):gsub('[/\\]+', '-')
	value = value:gsub('[%c]', ''):gsub('^%s+', ''):gsub('%s+$', '')
	if value == '' or value == '.' or value == '..' then return '_' end
	return value
end

function PublicationPaths.trimPrefix(value)
	return (tostring(value or ''):gsub('^/+', ''):gsub('/+$', ''))
end

function PublicationPaths.replacePrefix(value, oldPrefix, newPrefix)
	value = tostring(value or '')
	oldPrefix = PublicationPaths.trimPrefix(oldPrefix)
	newPrefix = PublicationPaths.trimPrefix(newPrefix)
	if oldPrefix == '' then return nil end
	if value == oldPrefix then return newPrefix end
	if value:sub(1, #oldPrefix + 1) == oldPrefix .. '/' then
		return newPrefix .. value:sub(#oldPrefix + 1)
	end
	return nil
end

local function appendPath(prefix, segment)
	segment = safeSegment(segment)
	if prefix == '' then return segment end
	return prefix .. '/' .. segment
end

function PublicationPaths.prefixFromHierarchy(settings, parents, name)
	local prefix = PublicationPaths.trimPrefix(settings and settings.objectPrefix)
	for _, parent in ipairs(parents or {}) do
		if parent.remoteCollectionId and parent.remoteCollectionId ~= '' then
			prefix = PublicationPaths.trimPrefix(parent.remoteCollectionId)
		else
			prefix = appendPath(prefix, parent.name)
		end
	end
	if name and name ~= '' then prefix = appendPath(prefix, name) end
	return prefix
end

function PublicationPaths.collectionPrefix(settings, collectionInfo)
	if not collectionInfo or collectionInfo.isDefaultCollection then
		return PublicationPaths.trimPrefix(settings and settings.objectPrefix)
	end
	if collectionInfo.remoteId and collectionInfo.remoteId ~= '' then
		return PublicationPaths.trimPrefix(collectionInfo.remoteId)
	end
	return PublicationPaths.prefixFromHierarchy(settings, collectionInfo.parents, collectionInfo.name)
end

function PublicationPaths.objectKey(settings, collectionInfo, photoId, fileName)
	local prefix = PublicationPaths.collectionPrefix(settings, collectionInfo)
	prefix = appendPath(prefix, 'photo-' .. safeSegment(photoId))
	return appendPath(prefix, fileName)
end

function PublicationPaths.thumbnailKey(photoKey)
	local directory = tostring(photoKey or ''):match('^(.*)/[^/]+$')
	return (directory and directory .. '/' or '') .. 'thumbnail.jpg'
end

function PublicationPaths.variantKey(photoKey, variantId)
	local directory = tostring(photoKey or ''):match('^(.*)/[^/]+$')
	local prefix = (directory and directory .. '/' or '') .. 'variants/'
	return prefix .. safeSegment(variantId) .. '.jpg'
end

function PublicationPaths.variantsPrefix(photoKey)
	local directory = tostring(photoKey or ''):match('^(.*)/[^/]+$')
	return (directory and directory .. '/' or '') .. 'variants/'
end

return PublicationPaths
