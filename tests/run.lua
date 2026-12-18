package.path = './src/?.lua;' .. package.path

local Config = require 'Config'
local SigV4 = require 'SigV4'
local Uri = require 'Uri'
local S3Client = require 'S3Client'
local Json = require 'Json'
local GalleryManifest = require 'GalleryManifest'
local PublicationPaths = require 'PublicationPaths'
local VariantPresets = require 'VariantPresets'
local MimeTypes = require 'MimeTypes'
local checks = 0


local function equal(actual, expected, message)
	checks = checks + 1
	if actual ~= expected then
		error((message or 'values differ') .. ': expected ' .. tostring(expected)
			.. ', got ' .. tostring(actual), 2)
	end
end

local validSettings = {
	endpoint = 'https://storage.example.test',
	region = 'test-1',
	bucket = 'photos',
	accessKeyId = 'test-access-key',
	secretAccessKey = 'test-secret-key',
}

equal(Config.validate(validSettings), true, 'complete settings should validate')
equal(Config.validate(nil), nil, 'nil settings should fail')
for _, bucket in ipairs({ 'MyBucket', 'ab', 'a..b', 'a.-b', 'a-.b', 'bucket.', '127.0.0.1', string.rep('a', 64) }) do
	local invalidBucketSettings = {}
	for key, value in pairs(validSettings) do invalidBucketSettings[key] = value end
	invalidBucketSettings.bucket = bucket
	equal(Config.validate(invalidBucketSettings), nil, 'invalid S3 bucket should fail: ' .. bucket)
end
for _, endpoint in ipairs({ 'https://user@storage.example.test', 'https://storage.example.test:99999',
	'https://storage.example.test:', 'https://storage example.test', 'https://storage.example.test?query=1' }) do
	local invalidEndpointSettings = {}
	for key, value in pairs(validSettings) do invalidEndpointSettings[key] = value end
	invalidEndpointSettings.endpoint = endpoint
	equal(Config.validate(invalidEndpointSettings), nil, 'invalid endpoint should fail: ' .. endpoint)
end
local localEndpointSettings = {}
for key, value in pairs(validSettings) do localEndpointSettings[key] = value end
localEndpointSettings.endpoint = 'http://127.0.0.1:9000'
equal(Config.validate(localEndpointSettings), true, 'local HTTP S3 endpoints are allowed')
local insecureEndpoint = {}
for key, value in pairs(validSettings) do insecureEndpoint[key] = value end
insecureEndpoint.endpoint = 'http://storage.example.test'
equal(Config.validate(insecureEndpoint), nil, 'remote HTTP endpoints should fail')
equal(Uri.encode('photos/été 10%.jpg', false),
	'photos/%C3%A9t%C3%A9%2010%25.jpg', 'S3 object key encoding')
equal(Uri.encode('a/b', true), 'a%2Fb', 'query value slash encoding')
equal(Uri.canonicalQuery({
	{ name = 'prefix', value = 'Photos/été' },
	{ name = 'list-type', value = '2' },
	{ name = 'marker', value = '' },
}), 'list-type=2&marker=&prefix=Photos%2F%C3%A9t%C3%A9', 'canonical query ordering')
equal(Json.encode({ caption = 'night\n"sky"', year = 2026 }),
	'{"caption":"night\\n\\"sky\\"","year":2026}', 'JSON escaping and stable key order')
equal(Json.decode('{"enabled":true,"items":[1,-2.5e2,null]}').items[2], -250,
	'JSON decoder reads numeric exponents')
equal(Json.decode('{"items":[null]}').items[1], Json.null, 'JSON decoder preserves null values')
equal(Json.decode('"\\u00e9"'), 'é', 'JSON decoder reads Unicode escapes')
equal(Json.decode('"\\ud83d\\ude80"'), '🚀', 'JSON decoder reads UTF-16 surrogate pairs')
equal(Json.encode(Json.decode('{"empty":{},"list":[]}')), '{"empty":{},"list":[]}',
	'JSON decoder preserves empty object and array values')
equal(GalleryManifest.build('Photos', { { key = 'photo.jpg', title = 'Night' } }),
	'{"photos":[{"key":"photo.jpg","title":"Night"}],"title":"Photos","version":1}',
	'gallery manifest serialization')
equal(GalleryManifest.sameGallery({
	{ id = 'Photos/New/photo-1/image.jpg', key = 'Photos/New/photo-1/image.jpg' },
	{ id = 'Photos/New/photo-2/image.jpg', key = 'Photos/New/photo-2/image.jpg' },
}, {
	{ id = 'Photos/New/photo-2/image.jpg', key = 'Photos/New/photo-2/image.jpg', title = 'Updated' },
	{ id = 'Photos/New/photo-1/image.jpg', key = 'Photos/New/photo-1/image.jpg' },
}), true, 'renamed gallery can safely resume over the same destination photos')
equal(GalleryManifest.sameGallery({
	{ id = 'Photos/New/photo-1/image.jpg', key = 'Photos/New/photo-1/image.jpg' },
}, {
	{ id = 'Photos/New/photo-2/image.jpg', key = 'Photos/New/photo-2/image.jpg' },
}), false, 'renamed gallery does not claim an unrelated destination manifest')
equal(GalleryManifest.sameGallery({}, {}), false, 'empty destination manifest is ambiguous')
local responsiveManifest = Json.decode(GalleryManifest.build('Portfolio', {
	{
		id = 'Gallery/photo-7/master.CR3',
		original = { key = 'Gallery/photo-7/master.CR3', format = 'CR3' },
		variants = { { id = 'fhd', maxEdge = 1920, key = 'Gallery/photo-7/variants/fhd.jpg' } },
	},
}))
equal(responsiveManifest.photos[1].original.format, 'CR3', 'manifest records the primary file format')
equal(responsiveManifest.photos[1].variants[1].key,
	'Gallery/photo-7/variants/fhd.jpg', 'manifest records each available responsive rendition')
equal(GalleryManifest.reorder('{"version":1,"title":"Photos","photos":[{"id":"a"},{"id":"b"}]}',
	{ 'b', 'a' }),
	'{"photos":[{"id":"b"},{"id":"a"}],"title":"Photos","version":1}',
	'gallery manifest order follows Lightroom published IDs')
local mergedManifestPhotos = GalleryManifest.mergePhotos({
	{ id = 'a', title = 'A' }, { id = 'b', title = 'old B' },
}, {
	b = { id = 'b', title = 'updated B' },
	c = { id = 'c', title = 'new C' },
}, { 'b', 'c' }, { 'c', 'a', 'b' })
equal(#mergedManifestPhotos, 3, 'manifest merges newly published photos')
equal(mergedManifestPhotos[1].id, 'c', 'manifest honors Lightroom custom order')
equal(mergedManifestPhotos[2].title, 'A', 'manifest retains existing photos')
equal(mergedManifestPhotos[3].title, 'updated B', 'manifest refreshes republishes')
local preservedVariantManifest = GalleryManifest.mergePhotos({
	{ id = 'a', variants = { { id = 'hd', key = 'a/variants/hd.jpg' } } },
}, { b = { id = 'b', variants = {} } }, { 'b' })
equal(preservedVariantManifest[1].variants[1].key, 'a/variants/hd.jpg',
	'manifest updates retain variant inventory for unchanged photos')
local manifestAfterDelete = GalleryManifest.mergePhotos(mergedManifestPhotos, nil, nil, nil, { b = true })
equal(#manifestAfterDelete, 2, 'manifest omits successfully deleted photos')
equal(PublicationPaths.collectionPrefix({ objectPrefix = '/site/' }, { isDefaultCollection = true }),
	'site', 'default gallery uses the configured root prefix')
equal(PublicationPaths.replacePrefix('Trips/Europe/photo.jpg', 'Trips', 'Vacations'),
	'Vacations/Europe/photo.jpg', 'prefix replacement updates descendants')
equal(PublicationPaths.replacePrefix('TripsArchive/photo.jpg', 'Trips', 'Vacations'), nil,
	'prefix replacement leaves similarly named sibling prefixes unchanged')
equal(PublicationPaths.prefixFromHierarchy({ objectPrefix = '/site/' }, {
	{ name = 'Trips' }, { name = '2026/Europe' },
}, 'Smart Picks'), 'site/Trips/2026-Europe/Smart Picks',
	'nested smart galleries map to safe S3 prefixes')
equal(PublicationPaths.prefixFromHierarchy({ objectPrefix = 'Photos' }, {
	{ name = 'Côte d’Azur & Alpes' },
}, 'Été + hiver'), 'Photos/Côte d’Azur & Alpes/Été + hiver',
	'collection names preserve accents and punctuation in S3 keys')
equal(PublicationPaths.prefixFromHierarchy({ objectPrefix = 'site' }, {
	{ name = 'Trips', remoteCollectionId = 'site/Trips' },
	{ name = 'Europe', remoteCollectionId = 'site/Trips/Europe' },
}, 'Favorites'), 'site/Trips/Europe/Favorites',
	'nested collection set remote IDs are treated as full prefixes')
equal(PublicationPaths.collectionPrefix({ objectPrefix = 'site' }, {
	name = 'Renamed', parents = { { name = 'Trips' } }, remoteId = '/site/Trips/Old/',
}), 'site/Trips/Old', 'stored remote gallery prefix remains stable')
equal(PublicationPaths.objectKey({ objectPrefix = 'site' }, {
	name = 'Smart Picks', isSmartCollection = true, parents = { { name = 'Trips' } },
}, '42/3', 'IMG 1.jpg'), 'site/Trips/Smart Picks/photo-42-3/IMG 1.jpg',
	'photo objects are scoped to their smart gallery hierarchy')
equal(PublicationPaths.thumbnailKey('site/Trips/photo-42/image.jpg'),
	'site/Trips/photo-42/thumbnail.jpg', 'thumbnail shares the photo object directory')
equal(PublicationPaths.variantKey('site/Trips/photo-42/image.jpg', 'fhd'),
	'site/Trips/photo-42/variants/fhd.jpg', 'JPEG variants use stable names beside the master')
equal(PublicationPaths.variantsPrefix('site/Trips/photo-42/image.jpg'),
	'site/Trips/photo-42/variants/', 'variant cleanup is scoped to one published photo')
equal(MimeTypes.forFileName('master.CR3'), 'application/octet-stream', 'unknown camera originals use a binary MIME type')
equal(MimeTypes.forFileName('master.TIFF'), 'image/tiff', 'TIFF MIME type is detected case-insensitively')
equal(MimeTypes.forFileName('master.jpeg'), 'image/jpeg', 'JPEG MIME type is detected')
equal(MimeTypes.forFileName('clip.MOV'), 'video/quicktime', 'QuickTime video MIME type is detected')
equal(MimeTypes.forFileName('clip.mp4'), 'video/mp4', 'MP4 video MIME type is detected')
local variantSettings = {}
VariantPresets.applyDefaults(variantSettings)
equal(variantSettings.variantSmall, true, 'small web rendition is enabled by default')
equal(variantSettings.variantHD, true, 'HD rendition is enabled by default')
equal(variantSettings.variantFHD, true, 'Full HD rendition is enabled by default')
equal(variantSettings.variant8K, false, 'large 8K rendition is opt-in by default')
equal(#VariantPresets.selected(variantSettings), 3, 'multiple responsive variants can be selected')
equal(VariantPresets.originalSelected({}), true, 'older settings default to Original enabled')
equal(VariantPresets.originalSelected({ variantOriginal = false }), false,
	'Original can be deselected independently of JPEG variants')
local variantPriority = VariantPresets.selected {
	variantSmall = true, variantHD = true, variantFHD = true,
	variant2K = true, variant4K = true, variant8K = true,
}
equal(variantPriority[1].id, '8k', 'largest selected JPEG is the first fallback')
equal(variantPriority[2].id, '4k', 'JPEG fallback order descends from 8K to 4K')
equal(variantPriority[#variantPriority].id, 'small', 'web JPEG is the last fallback')
equal(VariantPresets.quality({ variantJpegQuality = 105 }), 100, 'variant JPEG quality is capped at 100')
equal(VariantPresets.quality({ variantJpegQuality = 0 }), 1, 'variant JPEG quality has a nonzero minimum')
local variantWidth, variantHeight = VariantPresets.dimensions({ width = 4000, height = 3000 }, 1920)
equal(variantWidth, 1920, 'variant longest edge uses the selected maximum')
equal(variantHeight, 1440, 'variant dimensions preserve the image aspect ratio')
variantWidth, variantHeight = VariantPresets.dimensions({ width = 320, height = 240 }, 1280)
equal(variantWidth, 320, 'small photos are not enlarged')
equal(variantHeight, 240, 'small photo ratio is preserved')

for field in pairs(validSettings) do
	local incomplete = {}
	for key, value in pairs(validSettings) do
		if key ~= field then
			incomplete[key] = value
		end
	end
	local ok, message = Config.validate(incomplete)
	equal(ok, nil, field .. ' should be required')
	equal(message, field .. ' is required', 'missing field error')
end

local request = {
	method = 'GET',
	canonicalUri = '/test.txt',
	canonicalQueryString = '',
	headers = {
		host = 'examplebucket.s3.amazonaws.com',
		['x-amz-date'] = '20130524T000000Z',
		['x-amz-content-sha256'] = 'UNSIGNED-PAYLOAD',
	},
	payloadHash = 'UNSIGNED-PAYLOAD',
	timestamp = '20130524T000000Z',
	date = '20130524',
	region = 'us-east-1',
	service = 's3',
}
local canonicalRequest, signedHeaders = SigV4.canonicalRequest(request)
equal(signedHeaders, 'host;x-amz-content-sha256;x-amz-date', 'signed header order')
equal(canonicalRequest,
	'GET\n/test.txt\n\nhost:examplebucket.s3.amazonaws.com\n'
		.. 'x-amz-content-sha256:UNSIGNED-PAYLOAD\n'
		.. 'x-amz-date:20130524T000000Z\n\n'
		.. 'host;x-amz-content-sha256;x-amz-date\nUNSIGNED-PAYLOAD',
	'canonical request')

local hmacInputs = {}
local fakeCrypto = {
	sha256Hex = function(value)
		return 'HASH<' .. value .. '>'
	end,
	hmacSha256 = function(key, value, asHex)
		hmacInputs[#hmacInputs + 1] = { key = key, value = value, asHex = asHex }
		return (asHex and 'HEX<' or 'BIN<') .. value .. '>'
	end,
}
local authorization = SigV4.sign(request, {
	accessKeyId = 'AKIDEXAMPLE',
	secretAccessKey = 'secret',
}, fakeCrypto)
equal(#hmacInputs, 5, 'signing uses four key derivations and one signature')
equal(hmacInputs[1].key, 'AWS4secret', 'date key prefix')
equal(hmacInputs[1].value, '20130524', 'date key input')
equal(hmacInputs[5].asHex, true, 'signature must be hexadecimal')
equal(authorization:match('Credential=([^,]+)'),
	'AKIDEXAMPLE/20130524/us-east-1/s3/aws4_request', 'credential scope')

local function shellQuote(value)
	return "'" .. value:gsub("'", "'\\''") .. "'"
end

local function hex(value)
	return (value:gsub('.', function(byte)
		return string.format('%02x', string.byte(byte))
	end))
end

local function openssl(data, key)
	local inputPath, outputPath = os.tmpname(), os.tmpname()
	local input = assert(io.open(inputPath, 'wb'))
	input:write(data)
	input:close()
	local command = 'openssl dgst -sha256'
	if key then
		command = command .. ' -mac HMAC -macopt hexkey:' .. hex(key)
	end
	command = command .. ' -binary < ' .. shellQuote(inputPath) .. ' > ' .. shellQuote(outputPath)
	local status = os.execute(command)
	os.remove(inputPath)
	if status ~= true and status ~= 0 then
		os.remove(outputPath)
		error('OpenSSL failed; install OpenSSL to run SigV4 vector checks')
	end
	local output = assert(io.open(outputPath, 'rb'))
	local digest = output:read('*a')
	output:close()
	os.remove(outputPath)
	return digest
end

local realCrypto = {
	sha256Hex = function(value)
		return hex(openssl(value))
	end,
	hmacSha256 = function(key, value, asHex)
		local digest = openssl(value, key)
		return asHex and hex(digest) or digest
	end,
}
local awsVectorRequest = {
	method = 'GET',
	canonicalUri = '/test.txt',
	canonicalQueryString = '',
	headers = {
		host = 'examplebucket.s3.amazonaws.com',
		range = 'bytes=0-9',
		['x-amz-content-sha256'] = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
		['x-amz-date'] = '20130524T000000Z',
	},
	payloadHash = 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
	timestamp = '20130524T000000Z',
	date = '20130524',
	region = 'us-east-1',
	service = 's3',
}
local awsAuthorization = SigV4.sign(awsVectorRequest, {
	accessKeyId = 'AKIAIOSFODNN7EXAMPLE',
	secretAccessKey = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
}, realCrypto)
equal(awsAuthorization:match('Signature=(%x+)$'),
	'f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41',
	'AWS S3 SigV4 header-authentication vector')

local sentRequest
local mockUploadFailure
local s3 = S3Client.new {
	endpoint = 'https://storage.example.test/base/',
	region = 'us-east-1',
	bucket = 'photos',
	accessKeyId = 'AKIDEXAMPLE',
	secretAccessKey = 'secret',
	pathStyle = true,
	crypto = realCrypto,
	clock = function() return '20260504T120000Z' end,
	http = { request = function(_, request)
		sentRequest = request
		if mockUploadFailure then
			local failure = mockUploadFailure
			mockUploadFailure = nil
			return failure
		end
		return { status = 200, body = '' }
	end },
}
local objectTarget = s3:target('Album/été 10%.jpg')
equal(objectTarget.url,
	'https://storage.example.test/base/photos/Album/%C3%A9t%C3%A9%2010%25.jpg',
	'path-style S3 object URL')
local bucketScopedS3 = S3Client.new {
	endpoint = 'https://account.r2.cloudflarestorage.com/photos',
	region = 'auto',
	bucket = 'photos',
	accessKeyId = 'AKIDEXAMPLE',
	secretAccessKey = 'secret',
	pathStyle = true,
	crypto = realCrypto,
	clock = function() return '20260504T120000Z' end,
	http = { request = function() return { status = 200, body = '' } end },
}
equal(bucketScopedS3:target('Album/photo.jpg').url,
	'https://account.r2.cloudflarestorage.com/photos/Album/photo.jpg',
	'Cloudflare bucket S3 API URL is not double-prefixed')
equal(bucketScopedS3:target(nil).url,
	'https://account.r2.cloudflarestorage.com/photos',
	'Cloudflare bucket S3 API URL lists the configured bucket')
local listResponse = s3:listObjectsV2 { prefix = 'Album/été', maxKeys = 25 }
equal(listResponse.status, 200, 'S3 request status')
equal(sentRequest.url,
	'https://storage.example.test/base/photos?list-type=2&max-keys=25&prefix=Album%2F%C3%A9t%C3%A9',
	'ListObjectsV2 URL and canonical query')
equal(sentRequest.method, 'GET', 'ListObjectsV2 HTTP method')
equal(sentRequest.headers.host, nil, 'Host is signed and set by the HTTP library')
equal(sentRequest.headers.authorization:match('SignedHeaders=([^,]+)'),
	'host;x-amz-content-sha256;x-amz-date', 'signed S3 request headers')

s3:putObject('album/photo.jpg', '/tmp/rendered.jpg', 4096, { title = 'Sunset' }, 'image/jpeg')
equal(sentRequest.method, 'PUT', 'file upload uses PUT')
equal(sentRequest.body.kind, 'file', 'file upload remains streamed')
equal(sentRequest.body.size, 4096, 'file upload carries content length')
equal(sentRequest.headers['content-length'], '4096', 'file upload sends Content-Length')
equal(sentRequest.headers['x-amz-content-sha256'], 'UNSIGNED-PAYLOAD', 'streamed upload payload mode')
equal(sentRequest.headers.authorization:match('SignedHeaders=([^,]+)'),
	'content-type;host;x-amz-content-sha256;x-amz-date;x-amz-meta-title',
	'file upload leaves transport framing length out of SigV4 headers')
equal(sentRequest.headers['x-amz-meta-title'], 'Sunset', 'object metadata header')
mockUploadFailure = { status = 403,
	body = '<Error><Code>SignatureDoesNotMatch</Code><Message>signature mismatch</Message></Error>' }
local fallbackResponse = s3:putObject('album/photo.jpg', '/tmp/rendered.jpg', 4096,
	{ title = 'Sunset' }, 'image/jpeg')
equal(fallbackResponse.metadataHeadersOmitted, true, 'signature mismatch retries without optional metadata')
equal(sentRequest.headers['x-amz-meta-title'], nil, 'metadata fallback omits custom metadata headers')
mockUploadFailure = nil
s3:putObject('album/photo.jpg', '/tmp/rendered.jpg', 4096,
	{ title = 'Montréal' }, 'image/jpeg')
equal(sentRequest.headers['x-amz-meta-title'], '=?UTF-8?B?TW9udHLDqWFs?=',
	'non-ASCII object metadata uses RFC 2047 UTF-8 encoding')
s3:putObjectData('gallery.json', '{}', 'application/json')
equal(sentRequest.method, 'PUT', 'data upload uses PUT')
equal(sentRequest.body, '{}', 'small object body')
equal(sentRequest.headers['content-type'], 'application/json', 'small object content type')
s3:headObject('album/photo.jpg')
equal(sentRequest.method, 'HEAD', 'HEAD object method')
s3:getObject('album/photo.jpg')
equal(sentRequest.method, 'GET', 'GET object method')
s3:deleteObject('album/photo.jpg')
equal(sentRequest.method, 'DELETE', 'delete object method')
s3:copyObject('album/photo.jpg', 'new/photo.jpg')
equal(sentRequest.method, 'PUT', 'server-side copy uses PUT')
equal(sentRequest.headers['x-amz-copy-source'], '/photos/album/photo.jpg', 'copy source header')

local pages, pageRequests = 0, {}
local paginatedS3 = S3Client.new {
	endpoint = 'https://storage.example.test', region = 'us-east-1', bucket = 'photos',
	accessKeyId = 'AKIDEXAMPLE', secretAccessKey = 'secret', crypto = realCrypto,
	clock = function() return '20260504T120000Z' end,
	xml = { parseListObjects = function()
		pages = pages + 1
		return pages == 1 and { objects = { { key = 'a' } }, commonPrefixes = {},
			isTruncated = true, nextContinuationToken = 'token +/=' }
			or { objects = { { key = 'b' } }, commonPrefixes = {}, isTruncated = false }
	end },
	http = { request = function(_, request)
		pageRequests[#pageRequests + 1] = request.url
		return { status = 200, body = '<ListBucketResult/>' }
	end },
}
local allObjects = paginatedS3:listObjectsAll('folder/')
equal(#allObjects.objects, 2, 'list pagination accumulates objects')
equal(allObjects.objects[2].key, 'b', 'list pagination preserves page order')
equal(pageRequests[2]:find('continuation-token=token%20%2B%2F%3D', 1, true) ~= nil,
	true, 'continuation token is encoded in the next request')

local incompleteListingS3 = S3Client.new {
	endpoint = 'https://storage.example.test', region = 'us-east-1', bucket = 'photos',
	accessKeyId = 'AKIDEXAMPLE', secretAccessKey = 'secret', crypto = realCrypto,
	clock = function() return '20260504T120000Z' end,
	xml = { parseListObjects = function()
		return { objects = {}, commonPrefixes = {}, isTruncated = true }
	end },
	http = { request = function() return { status = 200, body = '<ListBucketResult/>' } end },
}
local incompleteListing, incompleteListingError = incompleteListingS3:listObjectsAll('folder/')
equal(incompleteListing, nil, 'truncated listing without a token must fail')
equal(incompleteListingError.message, 'S3 returned a truncated listing without a continuation token',
	'incomplete listing reports a protocol error')

local repeatedPages = 0
local repeatedTokenS3 = S3Client.new {
	endpoint = 'https://storage.example.test', region = 'us-east-1', bucket = 'photos',
	accessKeyId = 'AKIDEXAMPLE', secretAccessKey = 'secret', crypto = realCrypto,
	clock = function() return '20260504T120000Z' end,
	xml = { parseListObjects = function()
		repeatedPages = repeatedPages + 1
		return { objects = {}, commonPrefixes = {}, isTruncated = true, nextContinuationToken = 'repeat' }
	end },
	http = { request = function() return { status = 200, body = '<ListBucketResult/>' } end },
}
local repeatedListing, repeatedTokenError = repeatedTokenS3:listObjectsAll('folder/')
equal(repeatedListing, nil, 'repeated pagination token must fail instead of looping')
equal(repeatedTokenError.message, 'S3 repeated a continuation token while listing objects',
	'repeated token reports a protocol error')
equal(repeatedPages, 2, 'repeated token stops pagination immediately')

local requestCount, waited = 0, 0
local retryingS3 = S3Client.new {
	endpoint = 'https://storage.example.test',
	region = 'us-east-1',
	bucket = 'photos',
	accessKeyId = 'AKIDEXAMPLE',
	secretAccessKey = 'secret',
	crypto = realCrypto,
	clock = function() return '20260504T120000Z' end,
	maxRetries = 2,
	http = {
		request = function()
			requestCount = requestCount + 1
			if requestCount == 1 then
				return nil, { retryable = true, message = 'timeout' }
			end
			return { status = 200, body = '' }
		end,
		wait = function(_, delay) waited = waited + delay end,
	},
}
equal(retryingS3:headObject('folder/photo.jpg').status, 200, 'retry completes request')
equal(requestCount, 2, 'retry uses a second request')
equal(waited, 0.5, 'retry applies exponential backoff')

print('OK: ' .. checks .. ' assertions')
