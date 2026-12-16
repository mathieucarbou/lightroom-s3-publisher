local Json = {}
Json.null = {}
local objectMetatable = {}

function Json.object()
	return setmetatable({}, objectMetatable)
end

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
	if getmetatable(value) == objectMetatable then return false end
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
	if value == Json.null then return 'null' end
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

local function utf8Character(codePoint)
	if codePoint <= 0x7f then
		return string.char(codePoint)
	elseif codePoint <= 0x7ff then
		return string.char(0xc0 + math.floor(codePoint / 0x40), 0x80 + codePoint % 0x40)
	elseif codePoint <= 0xffff then
		return string.char(0xe0 + math.floor(codePoint / 0x1000),
			0x80 + math.floor(codePoint / 0x40) % 0x40, 0x80 + codePoint % 0x40)
	end
	return string.char(0xf0 + math.floor(codePoint / 0x40000),
		0x80 + math.floor(codePoint / 0x1000) % 0x40,
		0x80 + math.floor(codePoint / 0x40) % 0x40, 0x80 + codePoint % 0x40)
end

function Json.decode(text)
	assert(type(text) == 'string', 'JSON input must be a string')
	local position, length = 1, #text
	local function fail(message)
		error('invalid JSON at byte ' .. tostring(position) .. ': ' .. message, 0)
	end
	local function skipWhitespace()
		local character = text:sub(position, position)
		while position <= length and (character == ' ' or character == '\t'
			or character == '\r' or character == '\n') do
			position = position + 1
			character = text:sub(position, position)
		end
	end
	local function parseString()
		if text:sub(position, position) ~= '"' then fail('expected a string') end
		position = position + 1
		local parts = {}
		while position <= length do
			local character = text:sub(position, position)
			local byte = string.byte(text, position)
			position = position + 1
			if character == '"' then return table.concat(parts) end
			if character == '\\' then
				local escape = text:sub(position, position)
				position = position + 1
				local replacements = {
					['"'] = '"', ['\\'] = '\\', ['/'] = '/',
					b = '\b', f = '\f', n = '\n', r = '\r', t = '\t',
				}
				if replacements[escape] then
					parts[#parts + 1] = replacements[escape]
				elseif escape == 'u' then
					local digits = text:sub(position, position + 3)
					if #digits ~= 4 or not digits:match('^%x%x%x%x$') then fail('invalid Unicode escape') end
					local codePoint = tonumber(digits, 16)
					position = position + 4
					if codePoint >= 0xd800 and codePoint <= 0xdbff then
						if text:sub(position, position + 1) ~= '\\u' then fail('missing low surrogate') end
						local lowDigits = text:sub(position + 2, position + 5)
						if #lowDigits ~= 4 or not lowDigits:match('^%x%x%x%x$') then fail('invalid low surrogate') end
						local low = tonumber(lowDigits, 16)
						if low < 0xdc00 or low > 0xdfff then fail('invalid low surrogate') end
						codePoint = 0x10000 + (codePoint - 0xd800) * 0x400 + (low - 0xdc00)
						position = position + 6
					elseif codePoint >= 0xdc00 and codePoint <= 0xdfff then
						fail('unexpected low surrogate')
					end
					parts[#parts + 1] = utf8Character(codePoint)
				else
					fail('invalid string escape')
				end
			elseif byte < 32 then
				fail('unescaped control character in string')
			else
				parts[#parts + 1] = character
			end
		end
		fail('unterminated string')
	end

	local parseValue
	local function parseArray()
		position = position + 1
		skipWhitespace()
		local result = {}
		if text:sub(position, position) == ']' then position = position + 1; return result end
		while true do
			result[#result + 1] = parseValue()
			skipWhitespace()
			local separator = text:sub(position, position)
			if separator == ']' then position = position + 1; return result end
			if separator ~= ',' then fail('expected a comma or closing bracket') end
			position = position + 1
			skipWhitespace()
		end
	end
	local function parseObject()
		position = position + 1
		skipWhitespace()
		local result = Json.object()
		if text:sub(position, position) == '}' then position = position + 1; return result end
		while true do
			local key = parseString()
			skipWhitespace()
			if text:sub(position, position) ~= ':' then fail('expected a colon') end
			position = position + 1
			skipWhitespace()
			result[key] = parseValue()
			skipWhitespace()
			local separator = text:sub(position, position)
			if separator == '}' then position = position + 1; return result end
			if separator ~= ',' then fail('expected a comma or closing brace') end
			position = position + 1
			skipWhitespace()
		end
	end
	local function parseNumber()
		local start = position
		if text:sub(position, position) == '-' then position = position + 1 end
		local first = text:sub(position, position)
		if first == '0' then
			position = position + 1
			if text:sub(position, position):match('%d') then fail('leading zero in number') end
		elseif first:match('[1-9]') then
			position = position + 1
			while text:sub(position, position):match('%d') do position = position + 1 end
		else
			fail('invalid number')
		end
		if text:sub(position, position) == '.' then
			position = position + 1
			if not text:sub(position, position):match('%d') then fail('missing fraction digits') end
			while text:sub(position, position):match('%d') do position = position + 1 end
		end
		local exponent = text:sub(position, position)
		if exponent == 'e' or exponent == 'E' then
			position = position + 1
			local sign = text:sub(position, position)
			if sign == '+' or sign == '-' then position = position + 1 end
			if not text:sub(position, position):match('%d') then fail('missing exponent digits') end
			while text:sub(position, position):match('%d') do position = position + 1 end
		end
		local number = tonumber(text:sub(start, position - 1))
		if not number then fail('invalid number') end
		return number
	end

	parseValue = function()
		skipWhitespace()
		local character = text:sub(position, position)
		if character == '"' then return parseString() end
		if character == '{' then return parseObject() end
		if character == '[' then return parseArray() end
		if character == '-' or character:match('%d') then return parseNumber() end
		if text:sub(position, position + 3) == 'true' then position = position + 4; return true end
		if text:sub(position, position + 4) == 'false' then position = position + 5; return false end
		if text:sub(position, position + 3) == 'null' then position = position + 4; return Json.null end
		fail('unexpected value')
	end

	local value = parseValue()
	skipWhitespace()
	if position <= length then fail('trailing data') end
	return value
end

return Json
