-- Lightroom SDK adapter for the pure SigV4 signer.
local LrDigest = import 'LrDigest'

local Crypto = {}

function Crypto.sha256Hex(value)
	local hex = LrDigest.SHA256.digest(value)
	return hex
end

function Crypto.hmacSha256(key, value, asHex)
	local digester = LrDigest.HMAC.init('SHA256', key)
	assert(digester, 'Lightroom could not initialize HMAC-SHA256')
	digester:update(value)
	local hex, binary = digester:digest()
	if asHex then
		return hex
	end
	return binary
end

return Crypto
