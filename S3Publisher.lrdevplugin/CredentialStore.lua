local LrPasswords = import 'LrPasswords'

local CredentialStore = {}

local function key(accessKeyId, suffix)
	return 's3-publisher:' .. tostring(accessKeyId or '') .. ':' .. suffix
end

function CredentialStore.retrieve(accessKeyId)
	if not accessKeyId or accessKeyId == '' then
		return nil, nil
	end
	local secret = LrPasswords.retrieve(key(accessKeyId, 'secret'))
	local session = LrPasswords.retrieve(key(accessKeyId, 'session'))
	return secret ~= '' and secret or nil, session ~= '' and session or nil
end

function CredentialStore.store(accessKeyId, secretAccessKey, sessionToken)
	assert(accessKeyId and accessKeyId ~= '', 'access key ID is required before storing credentials')
	if secretAccessKey and secretAccessKey ~= '' then
		LrPasswords.store(key(accessKeyId, 'secret'), secretAccessKey)
	end
	if sessionToken and sessionToken ~= '' then
		LrPasswords.store(key(accessKeyId, 'session'), sessionToken)
	elseif sessionToken == '' then
		LrPasswords.store(key(accessKeyId, 'session'), '')
	end
end

function CredentialStore.clear(accessKeyId)
	if accessKeyId and accessKeyId ~= '' then
		LrPasswords.store(key(accessKeyId, 'secret'), '')
		LrPasswords.store(key(accessKeyId, 'session'), '')
	end
end

return CredentialStore
