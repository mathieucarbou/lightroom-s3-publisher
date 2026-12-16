local LrHttp = import 'LrHttp'
local LrTasks = import 'LrTasks'

local HttpAdapter = {}
local requestInProgress = false

function HttpAdapter:request(request)
	assert(LrTasks.canYield(), 'LrHttp must be called from a Lightroom asynchronous task')
	local headers = {}
	for name, value in pairs(request.headers or {}) do
		headers[#headers + 1] = { field = name, value = value }
	end

	local body = request.body
	local totalSize
	local file
	if type(body) == 'table' and body.kind == 'file' then
		file = assert(io.open(body.path, 'rb'), 'could not open rendered file for upload')
		totalSize = body.size
		body = function()
			return file:read(64 * 1024)
		end
	elseif body == nil then
		body = ''
	end

	-- Lightroom can run more than one publish task at once. Serialize its HTTP
	-- adapter calls so streamed request bodies and response state never overlap.
	while requestInProgress do LrTasks.sleep(0.05) end
	requestInProgress = true
	local result, responseHeaders
	local ok, err = LrTasks.pcall(function()
		if request.method == 'GET' then
			result, responseHeaders = LrHttp.get(request.url, headers, 120)
		else
			result, responseHeaders = LrHttp.post(request.url, body, headers, request.method, 120, totalSize)
		end
	end)
	requestInProgress = false
	if file then
		file:close()
	end
	if not ok then
		return nil, { kind = 'network', message = tostring(err), retryable = false }
	end
	if result == nil then
		local networkError = responseHeaders and responseHeaders.error
		local retryableCodes = {
			timedOut = true,
			cannotFindHost = true,
			cannotConnectToHost = true,
			resourceUnavailable = true,
			networkConnectionLost = true,
		}
		return nil, {
			kind = 'network',
			code = networkError and networkError.errorCode,
			message = networkError and networkError.name or 'network request failed',
			retryable = networkError and retryableCodes[networkError.errorCode] or false,
		}
	end
	return {
		status = responseHeaders and responseHeaders.status or 200,
		body = result,
		headers = responseHeaders or {},
	}
end

function HttpAdapter:wait(seconds)
	LrTasks.sleep(seconds)
end

return HttpAdapter
