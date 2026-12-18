local Profiles = require 'ProviderProfiles'
local VariantPresets = require 'VariantPresets'
local PublishServiceProvider = require 'PublishServiceProvider'
local LrDialogs = import 'LrDialogs'
local LrLogger = import 'LrLogger'
local LrPrefs = import 'LrPrefs'
local LrProgressScope = import 'LrProgressScope'
local LrTasks = import 'LrTasks'
local LrView = import 'LrView'
local bind = LrView.bind

local logger = LrLogger('S3Publisher')
logger:enable('logfile')

local provider = {}
local maintenanceQueue = {}
local maintenanceQueued = {}
local maintenanceWorkerRunning = false
local videoSettingMigrationPreference = 'videoIncludeSettingMigrated'
for name, value in pairs(PublishServiceProvider) do
	provider[name] = value
end

provider.supportsIncrementalPublish = 'only'
provider.hideSections = { 'exportLocation' }
provider.canExportVideo = true
provider.exportPresetFields = {
	{ key = 'LR_format', default = 'ORIGINAL' },
	{ key = 'LR_jpeg_quality', default = 0.9 },
	{ key = 'LR_includeVideoFiles', default = true },
	{ key = 'provider', default = 'r2' },
	{ key = 'endpoint', default = Profiles.all.r2.endpoint },
	{ key = 'region', default = 'auto' },
	{ key = 'bucket', default = '' },
	{ key = 'accessKeyId', default = '' },
	{ key = 'objectPrefix', default = '' },
	{ key = 'publicBaseUrl', default = '' },
	{ key = 'pathStyle', default = true },
	{ key = 'includeMetadata', default = true },
	{ key = 'variantOriginal', default = true },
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
	local pluginPrefs = LrPrefs.prefsForPlugin()
	if not pluginPrefs[videoSettingMigrationPreference] then
		-- Existing publish services predate this field and may have saved the
		-- Lightroom default (videos excluded). Enable source-video publishing
		-- once during migration; the user can still turn it off in the Video UI.
		propertyTable.LR_includeVideoFiles = true
	elseif propertyTable.LR_includeVideoFiles == nil then
		propertyTable.LR_includeVideoFiles = true
	end
	if propertyTable.variantJpegQuality == nil then propertyTable.variantJpegQuality = 90 end
	-- Existing publish services predate selectable original renditions. Keep
	-- their current behavior unless the user explicitly turns Original off.
	if propertyTable.variantOriginal == nil then propertyTable.variantOriginal = true end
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
	if reason == 'ok' then
		LrPrefs.prefsForPlugin()[videoSettingMigrationPreference] = true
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

local maintenanceSettingKeys = {
	'provider', 'endpoint', 'region', 'bucket', 'accessKeyId', 'secretAccessKey', 'sessionToken',
	'objectPrefix', 'publicBaseUrl', 'pathStyle', 'includeMetadata', 'variantOriginal', 'variantSmall', 'variantHD',
	'variantFHD', 'variant2K', 'variant4K', 'variant8K', 'variantJpegQuality',
}

local function maintenanceQueueKey(actionName, settings, targetItem)
	return table.concat({ actionName, settings.endpoint or '', settings.bucket or '',
		settings.accessKeyId or '', settings.objectPrefix or '',
		targetItem and tostring(targetItem) or 'all' }, '\0')
end

local function maintenanceTitle(actionName)
	return ({
		metadata = 'Updating S3 metadata',
		sync = 'Syncing S3 with Lightroom',
		variants = 'Updating S3 variants',
	})[actionName] or 'Running S3 maintenance'
end

local function runMaintenanceQueue()
	if maintenanceWorkerRunning then return end
	maintenanceWorkerRunning = true
	LrTasks.startAsyncTask(function()
		while #maintenanceQueue > 0 do
			local job = table.remove(maintenanceQueue, 1)
			local progress = job.progress
			progress:setCaption('Preparing…')
			local ok, failure = LrTasks.pcall(function()
				require('PublishServiceProvider').runMaintenance(job.action, job.settings, {
					onProgress = function(caption, completed, total)
						progress:setCaption(caption)
						progress:setPortionComplete(completed, total)
					end,
				}, job.targetItem)
			end)
			progress:done()
			maintenanceQueued[job.key] = nil
			if not ok then
				LrDialogs.message('S3 maintenance failed', tostring(failure))
			end
		end
		maintenanceWorkerRunning = false
	end, 'S3 Publisher maintenance queue')
end

local function maintenanceButton(f, title, actionName, settings, helpText, targetItem)
	return f:push_button {
		title = title,
		tooltip = helpText,
		action = function()
			-- Lightroom's property table is a proxy; pairs() does not reliably copy it.
			local snapshot = {}
			for _, key in ipairs(maintenanceSettingKeys) do snapshot[key] = settings[key] end
			local key = maintenanceQueueKey(actionName, snapshot, targetItem)
			if maintenanceQueued[key] then
				LrDialogs.message('S3 maintenance already queued',
					'This action is already running or waiting in the background queue.')
				return
			end
			maintenanceQueued[key] = true
			-- Create one Lightroom progress-list entry as soon as the task is
			-- accepted, including while it waits behind another maintenance job.
			local progress = LrProgressScope {
				title = maintenanceTitle(actionName), caption = 'Waiting in background queue',
			}
			progress:setCancelable(false)
			maintenanceQueue[#maintenanceQueue + 1] = {
				key = key, action = actionName, settings = snapshot, progress = progress,
				targetItem = targetItem,
			}
			runMaintenanceQueue()
		end,
	}
end

-- Lightroom adds its native Edit… context-menu command when this callback is
-- present. Keep the dialog scoped to the gallery selected in the Publish panel.
local function maintenanceView(f, publishSettings, info, targetItem, label)
	if not targetItem then return f:column { f:static_text { title = 'Select an existing gallery or folder to run maintenance.' } } end
	local title = info and (info.name or info.LR_liveName) or targetItem:getName()
	return f:column {
		spacing = f:control_spacing(),
		f:static_text { title = 'S3 maintenance for ' .. label .. ' “' .. title .. '”' },
		f:static_text { title = 'These actions are limited to this ' .. label .. ' and its nested galleries.' },
		maintenanceButton(f, 'Sync with Lightroom', 'sync', publishSettings,
			'Reconcile S3 objects only inside this ' .. label .. ' prefix.', targetItem),
		maintenanceButton(f, 'Update gallery metadata', 'metadata', publishSettings,
			'Rebuild manifests for galleries inside this ' .. label .. '.', targetItem),
		maintenanceButton(f, 'Update gallery variants', 'variants', publishSettings,
			'Reconcile responsive files and manifests inside this ' .. label .. '.', targetItem),
	}
end

local function findCollectionSet(container, name)
	if not container or type(name) ~= 'string' then return nil end
	for _, set in ipairs(container:getChildCollectionSets() or {}) do
		if set:getName() == name then return set end
		local found = findCollectionSet(set, name)
		if found then return found end
	end
	return nil
end

function provider.viewForCollectionSettings(f, publishSettings, info)
	local collection = info and info.publishedCollection
	return maintenanceView(f, publishSettings, info, collection, 'gallery')
end

function provider.viewForCollectionSetSettings(f, publishSettings, info)
	local collectionSet = info and (info.publishedCollectionSet or info.collectionSet)
	if not collectionSet and info then
		collectionSet = findCollectionSet(info.publishService, info.name or info.LR_liveName)
	end
	return maintenanceView(f, publishSettings, info, collectionSet, 'folder')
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
			title = LOC "$$$/S3Publisher/Connection/Section=S3 storage connection",
			f:column {
				spacing = f:control_spacing(),
				f:row {
					spacing = f:label_spacing(),
					f:static_text { title = LOC "$$$/S3Publisher/Connection/Provider=Provider", alignment = 'right', width = 145 },
					f:popup_menu {
						value = bind('provider'),
						items = Profiles.names(),
						width = 260,
					},
				},
				settingField(f, LOC "$$$/S3Publisher/Connection/Endpoint=S3 API endpoint", 'endpoint', 480),
				settingField(f, LOC "$$$/S3Publisher/Connection/Region=Region", 'region'),
				settingField(f, LOC "$$$/S3Publisher/Connection/Bucket=Bucket", 'bucket'),
				settingField(f, LOC "$$$/S3Publisher/Connection/AccessKey=Access Key ID", 'accessKeyId'),
				f:row {
					spacing = f:label_spacing(),
					f:static_text { title = LOC "$$$/S3Publisher/Connection/SecretKey=Secret Access Key", alignment = 'right', width = 145 },
					f:password_field { value = bind('secretAccessKey'), width = 260 },
				},
				f:row {
					spacing = f:label_spacing(),
					f:static_text { title = LOC "$$$/S3Publisher/Connection/SessionToken=Session Token (optional)", alignment = 'right', width = 145 },
					f:password_field { value = bind('sessionToken'), width = 260 },
				},
				settingField(f, LOC "$$$/S3Publisher/Connection/Prefix=Object prefix", 'objectPrefix'),
					settingField(f, LOC "$$$/S3Publisher/Connection/PublicURL=Public base URL (optional)", 'publicBaseUrl', 480),
				f:row {
					f:spacer { width = 145 },
					f:checkbox { title = LOC "$$$/S3Publisher/Connection/PathStyle=Use path-style addressing", value = bind('pathStyle') },
				},
				f:row {
					f:spacer { width = 145 },
					f:checkbox { title = LOC "$$$/S3Publisher/Connection/ObjectMetadata=Include photo metadata as object metadata", value = bind('includeMetadata') },
				},
				f:row {
					f:spacer { width = 145 },
					f:checkbox { title = LOC "$$$/S3Publisher/Connection/ClearCredentials=Clear saved credentials", value = bind('clearSavedCredentials') },
				},
				f:row {
					f:spacer { width = 145 },
					f:push_button {
						title = LOC "$$$/S3Publisher/Connection/Test=Test connection",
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
			title = LOC "$$$/S3Publisher/Maintenance/Section=S3 maintenance",
			f:column {
				spacing = f:control_spacing(),
				maintenanceButton(f, LOC "$$$/S3Publisher/Maintenance/Sync=Sync all", 'sync', propertyTable,
					LOC "$$$/S3Publisher/Maintenance/SyncHelp=Replicates Lightroom to S3: checks files and selected variants, rebuilds JSON, uploads missing items, and asks before deleting untracked objects."),
				f:static_text {
					title = LOC "$$$/S3Publisher/Maintenance/SyncDescription=Matches S3 files, selected variants, and JSON to Lightroom. Confirms before deleting untracked objects.",
					width = 500,
				},
				maintenanceButton(f, LOC "$$$/S3Publisher/Maintenance/Metadata=Update all metadata", 'metadata', propertyTable,
					LOC "$$$/S3Publisher/Maintenance/MetadataHelp=Rebuilds gallery.json files and collections.json from Lightroom. Repairs missing or invalid JSON."),
				f:static_text {
					title = LOC "$$$/S3Publisher/Maintenance/MetadataDescription=Rebuilds gallery.json and collections.json from Lightroom, repairing missing or invalid JSON.",
					width = 500,
				},
				maintenanceButton(f, LOC "$$$/S3Publisher/Maintenance/Variants=Update all variants", 'variants', propertyTable,
					LOC "$$$/S3Publisher/Maintenance/VariantsHelp=Creates selected missing JPEG sizes and removes sizes that are no longer selected."),
				f:static_text {
					title = LOC "$$$/S3Publisher/Maintenance/VariantsDescription=Creates selected missing JPEG sizes and removes deselected sizes.",
					width = 500,
				},
			},
		},
		{
			title = LOC "$$$/S3Publisher/Variants/Section=Images",
			f:column {
				spacing = f:control_spacing(),
				f:checkbox {
					title = LOC "$$$/S3Publisher/Variants/Original=Original",
					tooltip = LOC "$$$/S3Publisher/Variants/OriginalHelp=Includes Lightroom's primary image rendition.",
					value = bind('variantOriginal'),
				},
				f:row {
					f:checkbox { title = LOC "$$$/S3Publisher/Variants/8K=8K · 7680 px", value = bind('variant8K') },
					f:checkbox { title = LOC "$$$/S3Publisher/Variants/4K=4K · 3840 px", value = bind('variant4K') },
					f:checkbox { title = LOC "$$$/S3Publisher/Variants/2K=2K · 2048 px", value = bind('variant2K') },
				},
				f:row {
					f:checkbox { title = LOC "$$$/S3Publisher/Variants/FullHD=Full HD · 1920 px", value = bind('variantFHD') },
					f:checkbox { title = LOC "$$$/S3Publisher/Variants/HD=HD · 1280 px", value = bind('variantHD') },
					f:checkbox { title = LOC "$$$/S3Publisher/Variants/Web=Web thumbnail · 640 px", value = bind('variantSmall') },
				},
				f:row {
					f:static_text { title = LOC "$$$/S3Publisher/Variants/Quality=JPEG quality", alignment = 'right', width = 145 },
					f:edit_field { value = bind('variantJpegQuality'), width = 65 },
					f:static_text { title = '%' },
				},
			},
		},
	}
end

return provider
