local Profiles = {}

Profiles.all = {
	r2 = {
		name = 'Cloudflare R2',
		endpoint = 'https://<account-id>.r2.cloudflarestorage.com',
		region = 'auto',
		pathStyle = true,
	},
	b2 = {
		name = 'Backblaze B2',
		endpoint = 'https://s3.eu-central-003.backblazeb2.com',
		region = 'eu-central-003',
		pathStyle = true,
	},
	wasabi = {
		name = 'Wasabi',
		endpoint = 'https://s3.eu-west-2.wasabisys.com',
		region = 'eu-west-2',
		pathStyle = true,
	},
	scaleway = {
		name = 'Scaleway Object Storage',
		endpoint = 'https://s3.fr-par.scw.cloud',
		region = 'fr-par',
		pathStyle = false,
	},
	digitalocean = {
		name = 'DigitalOcean Spaces',
		endpoint = 'https://nyc3.digitaloceanspaces.com',
		region = 'us-east-1',
		pathStyle = false,
	},
	aws = {
		name = 'Amazon S3',
		endpoint = 'https://s3.us-east-1.amazonaws.com',
		region = 'us-east-1',
		pathStyle = false,
	},
	minio = {
		name = 'MinIO',
		endpoint = 'http://127.0.0.1:9000',
		region = 'us-east-1',
		pathStyle = true,
	},
	garage = {
		name = 'Garage',
		endpoint = 'http://127.0.0.1:3900',
		region = 'garage',
		pathStyle = true,
	},
	custom = {
		name = 'Custom S3 endpoint',
		endpoint = 'https://storage.example.com',
		region = 'us-east-1',
		pathStyle = true,
	},
}

function Profiles.names()
	return {
		{ title = Profiles.all.r2.name, value = 'r2' },
		{ title = Profiles.all.b2.name, value = 'b2' },
		{ title = Profiles.all.wasabi.name, value = 'wasabi' },
		{ title = Profiles.all.scaleway.name, value = 'scaleway' },
		{ title = Profiles.all.digitalocean.name, value = 'digitalocean' },
		{ title = Profiles.all.aws.name, value = 'aws' },
		{ title = Profiles.all.minio.name, value = 'minio' },
		{ title = Profiles.all.garage.name, value = 'garage' },
		{ title = Profiles.all.custom.name, value = 'custom' },
	}
end

function Profiles.apply(settings, provider)
	local profile = assert(Profiles.all[provider], 'unknown provider profile')
	settings.provider = provider
	settings.endpoint = profile.endpoint
	settings.region = profile.region
	settings.pathStyle = profile.pathStyle
end

return Profiles
