local SigV4 = require 'SigV4'
local Uri = require 'Uri'

local S3Client = {}
S3Client.__index = S3Client

local function parseEndpoint(endpoint)
	assert(type(endpoint) == 'string', 'endpoint is required')
	assert(not endpoint:find('[?#]'), 'endpoint must not include a query or fragment')
	local scheme, remainder = endpoint:match('^(https?)://(.+)$')
	assert(scheme and remainder, 'endpoint must be an HTTP or HTTPS URL')
	local authority, basePath = remainder:match('^([^/]+)(/.*)$')
	if not authority then
		authority, basePath = remainder, ''
	end
	assert(authority ~= '', 'endpoint host is required')
	assert(not authority:find('@', 1, true), 'endpoint must not include user information')
	if scheme == 'http' and authority ~= 'localhost' and not authority:match('^localhost:%d+$')
		and authority ~= '127.0.0.1' and not authority:match('^127%.0%.0%.1:%d+$') then
		error('HTTPS is required except for a local development endpoint')
	end
	basePath = (basePath or ''):gsub('/+$', '')
	return scheme, authority:lower(), basePath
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
		pathParts[#pathParts + 1] = '/' .. encodedBucket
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
	for name, value in pairs(requestHeaders or {}) do
		headers[string.lower(name)] = tostring(value)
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
			return nil, err or 'HTTP request failed'
		end
		if self.options.http.wait then
			self.options.http:wait(0.5 * (2 ^ attempt))
		end
	end
	return nil, err or 'HTTP request failed'
end

function S3Client:putObject(objectKey, filePath, size, metadata, contentType)
	local headers = { ['content-type'] = contentType or 'application/octet-stream' }
	for name, value in pairs(metadata or {}) do
		local safeName = string.lower(name):gsub('[^%w%-]', '-')
		headers['x-amz-meta-' .. safeName] = tostring(value):gsub('[%c]', ' ')
	end
	return self:request('PUT', objectKey, nil, {
		kind = 'file',
		path = filePath,
		size = size,
	}, headers, 'UNSIGNED-PAYLOAD')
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
		continuationToken = page.isTruncated and page.nextContinuationToken or nil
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
