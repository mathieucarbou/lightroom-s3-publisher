package.path = './src/?.lua;' .. package.path

local Config = require 'Config'
local SigV4 = require 'SigV4'
local Uri = require 'Uri'
local S3Client = require 'S3Client'
local Json = require 'Json'
local GalleryManifest = require 'GalleryManifest'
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
equal(GalleryManifest.build('Photos', { { key = 'photo.jpg', title = 'Night' } }),
	'{"photos":[{"key":"photo.jpg","title":"Night"}],"title":"Photos","version":1}',
	'gallery manifest serialization')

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
		return { status = 200, body = '' }
	end },
}
local objectTarget = s3:target('Album/été 10%.jpg')
equal(objectTarget.url,
	'https://storage.example.test/base/photos/Album/%C3%A9t%C3%A9%2010%25.jpg',
	'path-style S3 object URL')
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
equal(sentRequest.headers['x-amz-content-sha256'], 'UNSIGNED-PAYLOAD', 'streamed upload payload mode')
equal(sentRequest.headers['x-amz-meta-title'], 'Sunset', 'object metadata header')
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
