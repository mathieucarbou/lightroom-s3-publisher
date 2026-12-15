local LrPathUtils = import 'LrPathUtils'

function initPlugin()
	local pluginPath = _PLUGIN.path
	local bundledSource = LrPathUtils.child(pluginPath, 'src')
	local developmentSource = LrPathUtils.child(LrPathUtils.parent(pluginPath), 'src')
	package.path = bundledSource .. '/?.lua;' .. developmentSource .. '/?.lua;' .. package.path
end
