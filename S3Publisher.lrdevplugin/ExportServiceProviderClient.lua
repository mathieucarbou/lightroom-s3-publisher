local CredentialStore = require 'CredentialStore'
local S3Client = require 'S3Client'

local ClientFactory = {}

function ClientFactory.new(settings)
	local savedSecret, savedSession = CredentialStore.retrieve(settings.accessKeyId)
	local secretAccessKey = settings.secretAccessKey
	if not secretAccessKey or secretAccessKey == '' then secretAccessKey = savedSecret end
	local sessionToken = settings.sessionToken
	if not sessionToken or sessionToken == '' then sessionToken = savedSession end
	local valid, message = require('Config').validate {
		endpoint = settings.endpoint,
		region = settings.region,
		bucket = settings.bucket,
		accessKeyId = settings.accessKeyId,
		secretAccessKey = secretAccessKey,
	}
	assert(valid, message)
	return S3Client.new {
		endpoint = settings.endpoint,
		region = settings.region,
		bucket = settings.bucket,
		accessKeyId = settings.accessKeyId,
		secretAccessKey = secretAccessKey,
		sessionToken = sessionToken,
		pathStyle = settings.pathStyle,
		crypto = require 'LrDigestCrypto',
		http = require 'LrHttpAdapter',
		clock = function() return os.date('!%Y%m%dT%H%M%SZ') end,
		xml = require 'S3Xml',
	}
end

return ClientFactory
