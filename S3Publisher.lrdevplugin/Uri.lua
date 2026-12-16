-- URI encoding helpers used by S3 request construction.
local Uri = {}

local function isUnreserved(byte)
	return (byte >= 65 and byte <= 90)
		or (byte >= 97 and byte <= 122)
		or (byte >= 48 and byte <= 57)
		or byte == 45 or byte == 46 or byte == 95 or byte == 126
end

function Uri.encode(value, encodeSlash)
	local encoded = {}
	for index = 1, #value do
		local byte = string.byte(value, index)
		if isUnreserved(byte) or (byte == 47 and not encodeSlash) then
			encoded[#encoded + 1] = string.char(byte)
		else
			encoded[#encoded + 1] = string.format('%%%02X', byte)
		end
	end
	return table.concat(encoded)
end

function Uri.canonicalQuery(parameters)
	local encoded = {}
	for _, parameter in ipairs(parameters or {}) do
		encoded[#encoded + 1] = {
			name = Uri.encode(parameter.name, true),
			value = Uri.encode(parameter.value or '', true),
		}
	end
	table.sort(encoded, function(left, right)
		if left.name == right.name then
			return left.value < right.value
		end
		return left.name < right.name
	end)

	local pairsList = {}
	for _, parameter in ipairs(encoded) do
		pairsList[#pairsList + 1] = parameter.name .. '=' .. parameter.value
	end
	return table.concat(pairsList, '&')
end

return Uri
