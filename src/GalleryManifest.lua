local Json = require 'Json'

local GalleryManifest = {}

function GalleryManifest.build(title, photos)
	return Json.encode {
		version = 1,
		title = title,
		photos = photos,
	}
end

return GalleryManifest
