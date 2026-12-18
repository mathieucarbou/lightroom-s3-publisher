local SigV4 = require 'SigV4'
local Uri = require 'Uri'
local Config = require 'Config'

local S3Client = {}
S3Client.__index = S3Client

local function parseEndpoint(endpoint)
	local scheme, authority, basePath = Config.parseEndpoint(endpoint)
	assert(scheme, authority)
	return scheme, authority, basePath
end

function S3Client.new(options)
	assert(type(options) == 'table', 'options are required')
	assert(type(options.bucket) == 'string' and options.bucket ~= '', 'bucket is required')
	assert(type(options.region) == 'string' and options.region ~= '', 'region is required')
	assert(options.http and type(options.http.request) == 'function', 'HTTP transport is required')
	assert(options.crypto and type(options.crypto.sha256Hex) == 'function', 'crypto adapter is required')
	local scheme, authority, basePath = parseEndpoint(options.endpoint)
	return setmetatable({
		options = options,
		scheme = scheme,
		authority = authority,
		basePath = basePath,
	}, S3Client)
end

function S3Client:target(objectKey, parameters)
	local host = self.authority
	local pathParts = { self.basePath }
	local encodedBucket = Uri.encode(self.options.bucket, true)
	if self.options.pathStyle ~= false then
		-- Cloudflare's bucket Settings page exposes an S3 API URL that already
		-- ends in the bucket name. Accept that exact value as the endpoint while
		-- retaining the usual account-level endpoint behavior for other clients.
		local endpointPath = self.basePath:gsub('/+$', '')
		local bucketAlreadyInEndpoint = endpointPath:sub(-#encodedBucket - 1) == '/' .. encodedBucket
		if not bucketAlreadyInEndpoint then pathParts[#pathParts + 1] = '/' .. encodedBucket end
	else
		host = encodedBucket .. '.' .. host
	end
	if objectKey and objectKey ~= '' then
		pathParts[#pathParts + 1] = '/' .. Uri.encode(objectKey, false)
	end
	local path = table.concat(pathParts)
	if path == '' then
		path = '/'
	end
	local query = Uri.canonicalQuery(parameters)
	return {
		host = host,
		canonicalUri = path,
		canonicalQueryString = query,
		url = self.scheme .. '://' .. host .. path .. (query ~= '' and ('?' .. query) or ''),
	}
end

function S3Client:request(method, objectKey, parameters, body, requestHeaders, payloadHash)
	local target = self:target(objectKey, parameters)
	local timestamp = self.options.clock()
	local headers = {
		host = target.host,
		['x-amz-date'] = timestamp,
		['x-amz-content-sha256'] = payloadHash or self.options.crypto.sha256Hex(body or ''),
	}
	local unsignedHeaders = {}
	for name, value in pairs(requestHeaders or {}) do
		local lowerName = string.lower(name)
		if lowerName == 'content-length' then
			-- Keep Content-Length on the wire (R2 requires it for PUT), but do not
			-- sign it: HTTP transports may normalize this framing header for a
			-- streamed body, which would otherwise invalidate the SigV4 request.
			unsignedHeaders[lowerName] = tostring(value)
		else
			headers[lowerName] = tostring(value)
		end
	end
	if self.options.sessionToken and self.options.sessionToken ~= '' then
		headers['x-amz-security-token'] = self.options.sessionToken
	end
	local date = timestamp:sub(1, 8)
	local authorization = SigV4.sign({
		method = method,
		canonicalUri = target.canonicalUri,
		canonicalQueryString = target.canonicalQueryString,
		headers = headers,
		payloadHash = headers['x-amz-content-sha256'],
		timestamp = timestamp,
		date = date,
		region = self.options.region,
		service = 's3',
	}, {
		accessKeyId = self.options.accessKeyId,
		secretAccessKey = self.options.secretAccessKey,
	}, self.options.crypto)

	local outgoingHeaders = {}
	for name, value in pairs(headers) do
		if name ~= 'host' then
			outgoingHeaders[name] = value
		end
	end
	for name, value in pairs(unsignedHeaders) do outgoingHeaders[name] = value end
	outgoingHeaders.authorization = authorization
	local maxRetries = self.options.maxRetries or 2
	local response, err
	for attempt = 0, maxRetries do
		response, err = self.options.http:request({
			url = target.url,
			method = method,
			headers = outgoingHeaders,
			body = body,
		})
		local retryable = not response and type(err) == 'table' and err.retryable
		if response then
			local status = response.status or 0
			response.status = status
			if status >= 200 and status < 300 then
				return response
			end
			err = {
				kind = 'http',
				status = status,
				body = response.body,
				headers = response.headers,
			}
			retryable = status == 429 or status == 500
				or status == 502 or status == 503 or status == 504
			response = nil
		end
		if not retryable or attempt == maxRetries then
		if type(err) == 'table' then
			err.requestInfo = {
				method = method,
				objectKey = objectKey,
				canonicalUri = target.canonicalUri,
				signedHeaders = authorization:match('SignedHeaders=([^,]+)'),
			}
		end
			return nil, err or 'HTTP request failed'
		end
		if self.options.http.wait then
			self.options.http:wait(0.5 * (2 ^ attempt))
		end
	end
	return nil, err or 'HTTP request failed'
end

local function base64(value)
	local alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
	local encoded = {}
	for index = 1, #value, 3 do
		local first = string.byte(value, index)
		local second = string.byte(value, index + 1)
		local third = string.byte(value, index + 2)
		local combined = first * 65536 + (second or 0) * 256 + (third or 0)
		local a = math.floor(combined / 262144) % 64 + 1
		local b = math.floor(combined / 4096) % 64 + 1
		local c = math.floor(combined / 64) % 64 + 1
		local d = combined % 64 + 1
		encoded[#encoded + 1] = string.sub(alphabet, a, a)
		encoded[#encoded + 1] = string.sub(alphabet, b, b)
		encoded[#encoded + 1] = second and string.sub(alphabet, c, c) or '='
		encoded[#encoded + 1] = third and string.sub(alphabet, d, d) or '='
	end
	return table.concat(encoded)
end

local function metadataHeaderValue(value)
	value = tostring(value)
	for index = 1, #value do
		local byte = string.byte(value, index)
		if byte < 32 or byte > 126 then
			return '=?UTF-8?B?' .. base64(value) .. '?='
		end
	end
	return value
end

function S3Client:putObject(objectKey, filePath, size, metadata, contentType)
	local headers = {
		['content-length'] = tostring(size),
		['content-type'] = contentType or 'application/octet-stream',
	}
	for name, value in pairs(metadata or {}) do
		local safeName = string.lower(name):gsub('[^%w%-]', '-')
		headers['x-amz-meta-' .. safeName] = metadataHeaderValue(tostring(value):gsub('[%c]', ' '))
	end
	local body = {
		kind = 'file',
		path = filePath,
		size = size,
	}
	local response, err = self:request('PUT', objectKey, nil, body, headers, 'UNSIGNED-PAYLOAD')
	local signatureMismatch = type(err) == 'table' and err.status == 403
		and type(err.body) == 'string' and err.body:find('SignatureDoesNotMatch', 1, true)
	if response or not signatureMismatch or not next(metadata or {}) then return response, err end

	-- S3-compatible services and HTTP stacks do not handle non-ASCII custom
	-- metadata headers consistently. Retry once without optional object metadata;
	-- the full metadata remains in gallery.json.
	local fallbackHeaders = {
		['content-length'] = tostring(size),
		['content-type'] = contentType or 'application/octet-stream',
	}
	response, err = self:request('PUT', objectKey, nil, body, fallbackHeaders, 'UNSIGNED-PAYLOAD')
	if response then response.metadataHeadersOmitted = true end
	return response, err
end

function S3Client:putObjectData(objectKey, data, contentType)
	return self:request('PUT', objectKey, nil, data, {
		['content-type'] = contentType or 'application/octet-stream',
	}, self.options.crypto.sha256Hex(data))
end

function S3Client:getObject(objectKey)
	return self:request('GET', objectKey)
end

function S3Client:headObject(objectKey)
	return self:request('HEAD', objectKey)
end

function S3Client:deleteObject(objectKey)
	return self:request('DELETE', objectKey)
end

function S3Client:listObjectsV2(parameters)
	local query = {
		{ name = 'list-type', value = '2' },
		{ name = 'prefix', value = parameters and parameters.prefix or '' },
		{ name = 'max-keys', value = tostring(parameters and parameters.maxKeys or 1000) },
	}
	if parameters and parameters.continuationToken then
		query[#query + 1] = { name = 'continuation-token', value = parameters.continuationToken }
	end
	return self:request('GET', nil, query)
end

function S3Client:listObjectsAll(prefix)
	assert(self.options.xml and type(self.options.xml.parseListObjects) == 'function',
		'XML list parser is required')
	local result = { objects = {}, commonPrefixes = {} }
	local continuationToken
	local seenTokens = {}
	repeat
		local response, err = self:listObjectsV2 {
			prefix = prefix,
			continuationToken = continuationToken,
			maxKeys = 1000,
		}
		if not response then return nil, err end
		local page = self.options.xml.parseListObjects(response.body)
		for _, object in ipairs(page.objects) do result.objects[#result.objects + 1] = object end
		for _, commonPrefix in ipairs(page.commonPrefixes) do
			result.commonPrefixes[#result.commonPrefixes + 1] = commonPrefix
		end
		if page.isTruncated then
			local nextToken = page.nextContinuationToken
			if type(nextToken) ~= 'string' or nextToken == '' then
				return nil, { kind = 'protocol', message = 'S3 returned a truncated listing without a continuation token' }
			end
			if seenTokens[nextToken] then
				return nil, { kind = 'protocol', message = 'S3 repeated a continuation token while listing objects' }
			end
			seenTokens[nextToken] = true
			continuationToken = nextToken
		else
			continuationToken = nil
		end
	until not continuationToken
	return result
end

function S3Client:deletePrefix(prefix)
	local listing, err = self:listObjectsAll(prefix)
	if not listing then return nil, err end
	for _, object in ipairs(listing.objects) do
		local response, deleteErr = self:deleteObject(object.key)
		if not response then return nil, deleteErr end
	end
	return true
end

function S3Client:copyObject(sourceKey, targetKey)
	local Uri = require 'Uri'
	local source = '/' .. Uri.encode(self.options.bucket, true) .. '/' .. Uri.encode(sourceKey, false)
	return self:request('PUT', targetKey, nil, '', {
		['x-amz-copy-source'] = source,
	}, self.options.crypto.sha256Hex(''))
end

return S3Client
