local VariantPresets = {}

VariantPresets.all = {
	{ id = 'small', title = 'Web thumbnail', maxEdge = 640, setting = 'variantSmall', default = true },
	{ id = 'hd', title = 'HD', maxEdge = 1280, setting = 'variantHD', default = true },
	{ id = 'fhd', title = 'Full HD', maxEdge = 1920, setting = 'variantFHD', default = true },
	{ id = '2k', title = '2K', maxEdge = 2048, setting = 'variant2K', default = false },
	{ id = '4k', title = '4K', maxEdge = 3840, setting = 'variant4K', default = false },
	{ id = '8k', title = '8K', maxEdge = 7680, setting = 'variant8K', default = false },
}

function VariantPresets.applyDefaults(settings)
	local hasSelection = false
	for _, preset in ipairs(VariantPresets.all) do
		if settings[preset.setting] ~= nil then
			hasSelection = true
			break
		end
	end
	if not hasSelection then
		for _, preset in ipairs(VariantPresets.all) do
			settings[preset.setting] = preset.default
		end
	end
end

function VariantPresets.selected(settings)
	local result = {}
	for _, preset in ipairs(VariantPresets.all) do
		if settings[preset.setting] == true then result[#result + 1] = preset end
	end
	table.sort(result, function(left, right) return left.maxEdge > right.maxEdge end)
	return result
end

function VariantPresets.originalSelected(settings)
	-- Saved services from older plug-in versions have no explicit selection;
	-- retain their previous behavior, which always included the primary file.
	return not settings or settings.variantOriginal ~= false
end

function VariantPresets.quality(settings)
	local quality = tonumber(settings and settings.variantJpegQuality) or 90
	quality = math.floor(quality + 0.5)
	return math.max(1, math.min(100, quality))
end

function VariantPresets.dimensions(source, maxEdge)
	if type(source) ~= 'table' then return nil end
	local width = tonumber(source.width)
	local height = tonumber(source.height)
	if not width or not height or width <= 0 or height <= 0 then return nil end
	local longest = math.max(width, height)
	local scale = math.min(1, tonumber(maxEdge) / longest)
	return math.floor(width * scale + 0.5), math.floor(height * scale + 0.5)
end

return VariantPresets
