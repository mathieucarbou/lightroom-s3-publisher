local Json = require 'Json'

local GalleryManifest = {}

local function photoIdentityMap(photos)
	if type(photos) ~= 'table' or #photos == 0 then return nil end
	local identities = {}
	for _, photo in ipairs(photos) do
		if type(photo) ~= 'table' then return nil end
		local id = tostring(photo.id or '')
		local key = tostring(photo.key or (photo.original and photo.original.key) or '')
		if id == '' or key == '' or identities[id] then return nil end
		identities[id] = key
	end
	return identities
end

-- Reuse a destination during a retried move only when it describes the same
-- non-empty set of photos and primary object keys.
function GalleryManifest.sameGallery(existingPhotos, plannedPhotos)
	local existing = photoIdentityMap(existingPhotos)
	local planned = photoIdentityMap(plannedPhotos)
	if not existing or not planned then return false end
	for id, key in pairs(planned) do
		if existing[id] ~= key then return false end
	end
	for id in pairs(existing) do
		if planned[id] == nil then return false end
	end
	return true
end

function GalleryManifest.mergePhotos(existing, updates, updateOrder, remoteIdSequence, omitIds)
	local byId, naturalOrder = {}, {}
	for _, photo in ipairs(existing or {}) do
		local id = tostring(photo.id or '')
		if id ~= '' and not (omitIds and omitIds[id]) then
			byId[id] = photo
			naturalOrder[#naturalOrder + 1] = id
		end
	end
	for _, id in ipairs(updateOrder or {}) do
		id = tostring(id)
		if updates and updates[id] and not (omitIds and omitIds[id]) then
			if not byId[id] then naturalOrder[#naturalOrder + 1] = id end
			byId[id] = updates[id]
		end
	end

	local result, included = {}, {}
	for _, id in ipairs(remoteIdSequence or naturalOrder) do
		id = tostring(id)
		if byId[id] and not included[id] then
			result[#result + 1] = byId[id]
			included[id] = true
		end
	end
	for _, id in ipairs(naturalOrder) do
		if byId[id] and not included[id] then
			result[#result + 1] = byId[id]
			included[id] = true
		end
	end
	return result
end

function GalleryManifest.reorder(data, remoteIdSequence)
	local manifest = require('Json').decode(data)
	assert(type(manifest) == 'table' and type(manifest.photos) == 'table',
		'S3 gallery manifest does not contain a photo list')
	manifest.photos = GalleryManifest.mergePhotos(manifest.photos, nil, nil, remoteIdSequence)
	return require('Json').encode(manifest)
end

function GalleryManifest.build(title, photos)
	return Json.encode {
		version = 1,
		title = title,
		photos = photos,
	}
end

return GalleryManifest
