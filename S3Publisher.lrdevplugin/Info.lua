return {
	LrSdkVersion = 5.0,
	LrSdkMinimumVersion = 5.0,

	LrToolkitIdentifier = 'com.mathieucarbou.lightroom-s3-publisher',
	LrPluginName = LOC "$$$/S3Publisher/PluginName=Lightroom S3 Publisher",
	LrExportServiceProvider = {
		title = LOC "$$$/S3Publisher/ServiceName=S3 Compatible Storage",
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
