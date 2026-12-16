local Profiles = require 'ProviderProfiles'
local VariantPresets = require 'VariantPresets'
local PublishServiceProvider = require 'PublishServiceProvider'
local LrDialogs = import 'LrDialogs'
local LrLogger = import 'LrLogger'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'
local bind = LrView.bind

local logger = LrLogger('S3Publisher')
logger:enable('logfile')

local provider = {}
for name, value in pairs(PublishServiceProvider) do
	provider[name] = value
end

provider.supportsIncrementalPublish = 'only'
provider.hideSections = { 'exportLocation' }
provider.canExportVideo = true
provider.exportPresetFields = {
	{ key = 'LR_format', default = 'ORIGINAL' },
	{ key = 'LR_jpeg_quality', default = 0.9 },
	{ key = 'provider', default = 'r2' },
	{ key = 'endpoint', default = Profiles.all.r2.endpoint },
	{ key = 'region', default = 'auto' },
	{ key = 'bucket', default = '' },
	{ key = 'accessKeyId', default = '' },
	{ key = 'objectPrefix', default = '' },
	{ key = 'publicBaseUrl', default = '' },
	{ key = 'pathStyle', default = true },
	{ key = 'includeMetadata', default = true },
	{ key = 'variantSmall', default = true },
	{ key = 'variantHD', default = true },
	{ key = 'variantFHD', default = true },
	{ key = 'variant2K', default = false },
	{ key = 'variant4K', default = false },
	{ key = 'variant8K', default = false },
	{ key = 'variantJpegQuality', default = 90 },
}

function provider.startDialog(propertyTable)
	VariantPresets.applyDefaults(propertyTable)
	if propertyTable.variantJpegQuality == nil then propertyTable.variantJpegQuality = 90 end
	local credentialStore = require 'CredentialStore'
	propertyTable.secretAccessKey, propertyTable.sessionToken = credentialStore.retrieve(propertyTable.accessKeyId)
	propertyTable.secretAccessKey = propertyTable.secretAccessKey or ''
	propertyTable.sessionToken = propertyTable.sessionToken or ''
	propertyTable.clearSavedCredentials = false
	if propertyTable.provider == nil then
		Profiles.apply(propertyTable, 'r2')
	end
	propertyTable:addObserver('provider', function(_, key, newValue)
		Profiles.apply(propertyTable, newValue)
	end)
	propertyTable:addObserver('accessKeyId', function(_, key, newValue)
		local secret, session = credentialStore.retrieve(newValue)
		propertyTable.secretAccessKey = secret or ''
		propertyTable.sessionToken = session or ''
	end)
end

function provider.endDialog(propertyTable, reason)
	local credentialStore = require 'CredentialStore'
	if reason == 'ok' and propertyTable.accessKeyId and propertyTable.accessKeyId ~= '' then
		if propertyTable.clearSavedCredentials then
			credentialStore.clear(propertyTable.accessKeyId)
		else
			credentialStore.store(propertyTable.accessKeyId,
				propertyTable.secretAccessKey, propertyTable.sessionToken)
		end
	end
	propertyTable.secretAccessKey = nil
	propertyTable.sessionToken = nil
end

local function settingField(f, title, name, width)
	return f:row {
		spacing = f:label_spacing(),
		f:static_text { title = title, alignment = 'right', width = 145 },
		f:edit_field { value = bind(name), width = width or 260 },
	}
end

local function makeClient(settings)
	return require('ExportServiceProviderClient').new(settings)
end

local function connectionFailureMessage(failure)
	if type(failure) ~= 'table' then return tostring(failure or 'No response from the S3 service') end
	if failure.status then
		local details = {}
		if failure.body and failure.body ~= '' then
			local ok, parsed = pcall(function() return require('S3Xml').parseError(failure.body) end)
			if ok and parsed then
				if parsed.code then details[#details + 1] = parsed.code end
				if parsed.message then details[#details + 1] = parsed.message end
				if parsed.requestId then details[#details + 1] = 'request ' .. parsed.requestId end
			end
		end
		return 'HTTP ' .. tostring(failure.status)
			.. (#details > 0 and (': ' .. table.concat(details, ' — ')) or '')
	end
	return failure.message or failure.code or 'S3 network request failed'
end

function provider.sectionsForTopOfDialog(f, propertyTable)
	return {
		{
			title = 'S3 storage connection',
			f:column {
				spacing = f:control_spacing(),
				f:row {
					spacing = f:label_spacing(),
					f:static_text { title = 'Provider', alignment = 'right', width = 145 },
					f:popup_menu {
						value = bind('provider'),
						items = Profiles.names(),
						width = 260,
					},
				},
					settingField(f, 'S3 API endpoint', 'endpoint', 480),
				settingField(f, 'Region', 'region'),
				settingField(f, 'Bucket', 'bucket'),
				settingField(f, 'Access Key ID', 'accessKeyId'),
				f:row {
					spacing = f:label_spacing(),
					f:static_text { title = 'Secret Access Key', alignment = 'right', width = 145 },
					f:password_field { value = bind('secretAccessKey'), width = 260 },
				},
				f:row {
					spacing = f:label_spacing(),
					f:static_text { title = 'Session Token (optional)', alignment = 'right', width = 145 },
					f:password_field { value = bind('sessionToken'), width = 260 },
				},
				settingField(f, 'Object prefix', 'objectPrefix'),
					settingField(f, 'Public base URL (optional)', 'publicBaseUrl', 480),
				f:row {
					f:spacer { width = 145 },
					f:checkbox { title = 'Use path-style addressing', value = bind('pathStyle') },
				},
				f:row {
					f:spacer { width = 145 },
					f:checkbox { title = 'Include photo metadata as object metadata', value = bind('includeMetadata') },
				},
				f:row {
					f:spacer { width = 145 },
					f:checkbox { title = 'Clear saved credentials', value = bind('clearSavedCredentials') },
				},
				f:row {
					f:spacer { width = 145 },
					f:push_button {
						title = 'Test connection',
						action = function()
							LrTasks.startAsyncTask(function()
								local ok, responseOrError, requestError = LrTasks.pcall(function()
									return makeClient(propertyTable):listObjectsV2 { maxKeys = 1 }
								end)
								if ok and responseOrError then
									LrDialogs.message('Connection successful', 'S3 ListObjectsV2 returned HTTP ' .. tostring(responseOrError.status))
								else
									local failure = ok and requestError or responseOrError
									local message = connectionFailureMessage(failure)
									logger:error('S3 connection test failed: ' .. message)
									LrDialogs.message('Connection failed', message .. '\nCheck the endpoint, region, bucket, and credentials.')
								end
							end, 'S3 Publisher connection test')
						end,
					},
				},
			},
		},
		{
			title = 'Responsive JPEG variants',
			f:column {
				spacing = f:control_spacing(),
				f:row {
					f:checkbox { title = 'Web thumbnail · 640 px', value = bind('variantSmall') },
					f:checkbox { title = 'HD · 1280 px', value = bind('variantHD') },
					f:checkbox { title = 'Full HD · 1920 px', value = bind('variantFHD') },
				},
				f:row {
					f:checkbox { title = '2K · 2048 px', value = bind('variant2K') },
					f:checkbox { title = '4K · 3840 px', value = bind('variant4K') },
					f:checkbox { title = '8K · 7680 px', value = bind('variant8K') },
				},
				f:row {
					f:static_text { title = 'JPEG quality', alignment = 'right', width = 145 },
					f:edit_field { value = bind('variantJpegQuality'), width = 65 },
					f:static_text { title = '%' },
				},
			},
		},
	}
end

return provider
