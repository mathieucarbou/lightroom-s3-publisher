return {
	LrSdkVersion = 5.0,
	LrSdkMinimumVersion = 5.0,

	LrToolkitIdentifier = 'com.mathieucarbou.lightroom-s3-publisher',
	LrPluginName = 'Lightroom S3 Publisher',
	LrPluginInit = 'PluginInit.lua',
	LrExportServiceProvider = {
		title = 'S3 Compatible Storage',
		file = 'ExportServiceProvider.lua',
	},
	LrLibraryMenuItems = {
		{
			title = 'Lightroom S3 Publisher: Run Self-Test',
			file = 'SelfTest.lua',
		},
	},

	VERSION = { major = 1, minor = 0, revision = 0, build = 'dev' },
}
