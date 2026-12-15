-- Pure configuration checks. Keep this module independent of Lightroom APIs.
local Config = {}

local requiredFields = {
	'endpoint',
	'region',
	'bucket',
	'accessKeyId',
	'secretAccessKey',
}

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

	local endpoint = settings.endpoint
	if endpoint:find('[?#]') then
		return nil, 'endpoint must not include a query or fragment'
	end
	local scheme, remainder = endpoint:match('^(https?)://(.+)$')
	local authority = remainder and remainder:match('^([^/]+)')
	if not scheme or not authority or authority:find('@', 1, true) then
		return nil, 'endpoint must be an HTTP or HTTPS URL without user information'
	end
	if scheme == 'http' and authority ~= 'localhost' and not authority:match('^localhost:%d+$')
		and authority ~= '127.0.0.1' and not authority:match('^127%.0%.0%.1:%d+$') then
		return nil, 'HTTPS is required except for a local development endpoint'
	end
	if #settings.bucket < 3 or settings.bucket:find('[^%w%.%-]') then
		return nil, 'bucket must be at least three characters and use letters, digits, dots, or hyphens'
	end

	return true
end

return Config
