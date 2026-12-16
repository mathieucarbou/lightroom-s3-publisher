local LrDialogs = import 'LrDialogs'
local LrTasks = import 'LrTasks'

local function run()
	local crypto = require 'LrDigestCrypto'
	local SigV4 = require 'SigV4'
	local Uri = require 'Uri'
	assert(crypto.sha256Hex('') == 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
		'SHA-256 test vector failed')
	assert(crypto.hmacSha256('key', 'The quick brown fox jumps over the lazy dog', true)
		== 'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8',
		'HMAC-SHA256 test vector failed')
	assert(Uri.encode('photos/été 10%.jpg', false) == 'photos/%C3%A9t%C3%A9%2010%25.jpg',
		'S3 URI encoding test failed')
	local payloadHash = crypto.sha256Hex('')
	local authorization = SigV4.sign({
		method = 'GET',
		canonicalUri = '/test.txt',
		canonicalQueryString = '',
		headers = {
			host = 'examplebucket.s3.amazonaws.com',
			range = 'bytes=0-9',
			['x-amz-content-sha256'] = payloadHash,
			['x-amz-date'] = '20130524T000000Z',
		},
		payloadHash = payloadHash,
		timestamp = '20130524T000000Z',
		date = '20130524',
		region = 'us-east-1',
		service = 's3',
	}, {
		accessKeyId = 'AKIAIOSFODNN7EXAMPLE',
		secretAccessKey = 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
	}, crypto)
	assert(authorization:match('Signature=(%x+)$')
		== 'f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41',
		'AWS SigV4 test vector failed')
end

LrTasks.startAsyncTask(function()
	local ok, failure = LrTasks.pcall(run)
	if ok then
		LrDialogs.message('Self-test passed',
			'SHA-256, HMAC-SHA256, S3 URI encoding, and AWS SigV4 passed.')
	else
		LrDialogs.message('Self-test failed', tostring(failure), 'critical')
	end
end, 'S3 Publisher self-test')
