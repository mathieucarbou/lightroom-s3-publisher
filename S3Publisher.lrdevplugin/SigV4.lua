-- AWS Signature Version 4 request signing primitives.
-- Crypto functions are injected so canonicalization can be tested outside Lightroom.
local SigV4 = {}

local function trimAndCollapse(value)
	return (tostring(value):gsub('^%s+', ''):gsub('%s+$', ''):gsub('%s+', ' '))
end

function SigV4.canonicalHeaders(headers)
	local names = {}
	local normalized = {}
	for name, value in pairs(headers) do
		local lowerName = string.lower(name)
		names[#names + 1] = lowerName
		normalized[lowerName] = trimAndCollapse(value)
	end
	table.sort(names)

	local lines = {}
	for _, name in ipairs(names) do
		lines[#lines + 1] = name .. ':' .. normalized[name] .. '\n'
	end
	return table.concat(lines), table.concat(names, ';')
end

function SigV4.canonicalRequest(request)
	local canonicalHeaders, signedHeaders = SigV4.canonicalHeaders(request.headers)
	return table.concat({
		request.method,
		request.canonicalUri,
		request.canonicalQueryString or '',
		canonicalHeaders,
		signedHeaders,
		request.payloadHash,
	}, '\n'), signedHeaders
end

function SigV4.stringToSign(request, crypto)
	local canonicalRequest = SigV4.canonicalRequest(request)
	local scope = request.date .. '/' .. request.region .. '/' .. (request.service or 's3') .. '/aws4_request'
	local value = table.concat({
		'AWS4-HMAC-SHA256',
		request.timestamp,
		scope,
		crypto.sha256Hex(canonicalRequest),
	}, '\n')
	return value, scope, canonicalRequest
end

function SigV4.sign(request, credentials, crypto)
	assert(type(crypto) == 'table' and type(crypto.sha256Hex) == 'function'
		and type(crypto.hmacSha256) == 'function', 'crypto adapter is incomplete')
	assert(type(request.timestamp) == 'string' and #request.timestamp == 16,
		'timestamp must use YYYYMMDDTHHMMSSZ format')
	assert(type(request.date) == 'string' and #request.date == 8,
		'date must use YYYYMMDD format')
	assert(request.timestamp:sub(1, 8) == request.date,
		'date must match the timestamp')
	assert(type(request.headers) == 'table' and request.headers.host,
		'a host header is required')
	assert(request.headers['x-amz-date'] == request.timestamp,
		'x-amz-date must match the timestamp')
	assert(request.headers['x-amz-content-sha256'] == request.payloadHash,
		'x-amz-content-sha256 must match the payload hash')
	assert(type(credentials.accessKeyId) == 'string' and credentials.accessKeyId ~= '',
		'access key ID is required')
	assert(type(credentials.secretAccessKey) == 'string' and credentials.secretAccessKey ~= '',
		'secret access key is required')

	local stringToSign, scope = SigV4.stringToSign(request, crypto)
	local dateKey = crypto.hmacSha256('AWS4' .. credentials.secretAccessKey, request.date)
	local regionKey = crypto.hmacSha256(dateKey, request.region)
	local serviceKey = crypto.hmacSha256(regionKey, request.service or 's3')
	local signingKey = crypto.hmacSha256(serviceKey, 'aws4_request')
	local signature = crypto.hmacSha256(signingKey, stringToSign, true)
	local canonicalRequest, signedHeaders = SigV4.canonicalRequest(request)

	return 'AWS4-HMAC-SHA256 Credential=' .. credentials.accessKeyId .. '/' .. scope
		.. ', SignedHeaders=' .. signedHeaders .. ', Signature=' .. signature,
		canonicalRequest, stringToSign
end

return SigV4
