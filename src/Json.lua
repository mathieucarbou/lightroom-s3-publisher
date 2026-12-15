local Json = {}

local escapes = {
	['"'] = '\\"',
	['\\'] = '\\\\',
	['\b'] = '\\b',
	['\f'] = '\\f',
	['\n'] = '\\n',
	['\r'] = '\\r',
	['\t'] = '\\t',
}

local function encodeString(value)
	return '"' .. value:gsub('[%z\1-\31"\\]', function(character)
		return escapes[character] or string.format('\\u%04x', string.byte(character))
	end) .. '"'
end

local function isArray(value)
	local count, largest = 0, 0
	for key in pairs(value) do
		if type(key) ~= 'number' or key < 1 or key % 1 ~= 0 then
			return false
		end
		count = count + 1
		if key > largest then largest = key end
	end
	return count == largest
end

local function encode(value)
	local kind = type(value)
	if kind == 'nil' then return 'null' end
	if kind == 'boolean' then return value and 'true' or 'false' end
	if kind == 'string' then return encodeString(value) end
	if kind == 'number' then
		assert(value == value and value ~= math.huge and value ~= -math.huge, 'invalid JSON number')
		return string.format('%.14g', value)
	end
	assert(kind == 'table', 'unsupported JSON value type: ' .. kind)

	local parts = {}
	if isArray(value) then
		for index = 1, #value do parts[#parts + 1] = encode(value[index]) end
		return '[' .. table.concat(parts, ',') .. ']'
	end
	local keys = {}
	for key in pairs(value) do
		assert(type(key) == 'string', 'JSON object keys must be strings')
		keys[#keys + 1] = key
	end
	table.sort(keys)
	for _, key in ipairs(keys) do
		parts[#parts + 1] = encodeString(key) .. ':' .. encode(value[key])
	end
	return '{' .. table.concat(parts, ',') .. '}'
end

function Json.encode(value)
	return encode(value)
end

return Json
