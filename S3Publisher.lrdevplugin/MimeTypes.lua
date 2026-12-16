local MimeTypes = {}

local byExtension = {
	avif = 'image/avif',
	avi = 'video/x-msvideo',
	dng = 'image/x-adobe-dng',
	heic = 'image/heic',
	m2ts = 'video/mp2t',
	m4v = 'video/x-m4v',
	mov = 'video/quicktime',
	mp4 = 'video/mp4',
	mpeg = 'video/mpeg',
	mpg = 'video/mpeg',
	jpeg = 'image/jpeg',
	jpg = 'image/jpeg',
	jxl = 'image/jxl',
	png = 'image/png',
	psb = 'application/vnd.adobe.photoshop',
	psd = 'image/vnd.adobe.photoshop',
	mts = 'video/mp2t',
	tif = 'image/tiff',
	tiff = 'image/tiff',
	webm = 'video/webm',
	wmv = 'video/x-ms-wmv',
}

function MimeTypes.forFileName(fileName)
	local extension = tostring(fileName or ''):match('%.([^./\\]+)$')
	if not extension then return 'application/octet-stream' end
	return byExtension[extension:lower()] or 'application/octet-stream'
end

return MimeTypes
