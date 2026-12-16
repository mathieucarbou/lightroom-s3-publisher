-- Pure configuration checks. Keep this module independent of Lightroom APIs.
local Config = {}

local requiredFields = {
	'endpoint',
	'region',
	'bucket',
	'accessKeyId',
	'secretAccessKey',
}

function Config.parseEndpoint(endpoint)
	if type(endpoint) ~= 'string' then return nil, 'endpoint must be a URL string' end
	if endpoint:find('[?#]') then return nil, 'endpoint must not include a query or fragment' end
	local scheme, remainder = endpoint:match('^(https?)://(.+)$')
	if not scheme then return nil, 'endpoint must be an HTTP or HTTPS URL' end
	local authority, basePath = remainder:match('^([^/]+)(/.*)$')
	if not authority then authority, basePath = remainder, '' end
	if authority == '' or authority:find('@', 1, true) or authority:find('[%s%c]') then
		return nil, 'endpoint must have a valid host without user information or whitespace'
	end

	local host, port
	if authority:sub(1, 1) == '[' then
		host, port = authority:match('^(%[[%x:%.]+%]):?(%d*)$')
		if not host or not host:find(':', 1, true) then
			return nil, 'endpoint must use a valid bracketed IPv6 host'
		end
	else
		host, port = authority:match('^([^:]+):?(%d*)$')
		if not host or host:find('[^%w%.%-]') then return nil, 'endpoint must have a valid host' end
	end
	if authority:sub(-1) == ':' then return nil, 'endpoint port must be between 1 and 65535' end
	if port ~= '' and (tonumber(port) < 1 or tonumber(port) > 65535) then
		return nil, 'endpoint port must be between 1 and 65535'
	end
	if not host or host == '' then return nil, 'endpoint host is required' end

	local hostName = host:sub(1, 1) == '[' and host:sub(2, -2) or host
	if scheme == 'http' and hostName ~= 'localhost' and hostName ~= '127.0.0.1' and hostName ~= '::1' then
		return nil, 'HTTPS is required except for a local development endpoint'
	end
	local normalizedBasePath = (basePath or ''):gsub('/+$', '')
	return scheme, authority:lower(), normalizedBasePath
end

function Config.validate(settings)
	if type(settings) ~= 'table' then
		return nil, 'settings must be a table'
	end

	for _, field in ipairs(requiredFields) do
		local value = settings[field]
		if type(value) ~= 'string' or value == '' then
			return nil, field .. ' is required'
		end
	end

	local scheme, endpointError = Config.parseEndpoint(settings.endpoint)
	if not scheme then return nil, endpointError end
	local bucket = settings.bucket
	if #bucket < 3 or #bucket > 63
		or not bucket:match('^[a-z0-9][a-z0-9%.%-]*[a-z0-9]$')
		or bucket:find('%.%.')
		or bucket:match('^%d+%.%d+%.%d+%.%d+$') then
		return nil, 'bucket must be 3 to 63 lowercase letters, digits, dots, or hyphens, with alphanumeric ends'
	end
	for label in bucket:gmatch('[^.]+') do
		if label:sub(1, 1) == '-' or label:sub(-1) == '-' then
			return nil, 'bucket labels must start and end with a lowercase letter or digit'
		end
	end

	return true
end

return Config
