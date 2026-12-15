# Configure a Publish Service

The service exposes a provider profile plus editable S3 connection settings.

## Connection settings

| Setting | Purpose |
| --- | --- |
| Provider | Supplies defaults for a known S3-compatible service. |
| Endpoint | HTTPS API endpoint, including an account or region component when required. |
| Region | Region used in the SigV4 credential scope; R2 uses `auto`. |
| Bucket | Destination bucket. |
| Access Key ID | S3 access key identifier. |
| Secret Access Key | Stored with Lightroom's protected password API. |
| Session Token | Optional temporary AWS credential token. |
| Object Prefix | Optional root path for published files. |
| Public Base URL | Optional visitor-facing URL, independent of the API endpoint. |
| Path-style addressing | Sends the bucket in the URL path instead of the host name. |
| Include metadata | Adds selected title, caption, creator, copyright, and capture metadata to the S3 object. |
| Generate JPEG thumbnails | Writes a Lightroom-generated JPEG thumbnail next to each published photo. |
| Thumbnail size | Requested thumbnail width and height in pixels, clamped to 64–2000. |

R2, Backblaze B2, Wasabi, Scaleway, DigitalOcean Spaces, AWS, MinIO, Garage, and custom profiles prefill endpoint, region, and addressing defaults. Edit these values when your provider requires a different configuration. See [S3-compatible providers](providers.md) for the defaults and region notes.

## Export settings

Lightroom's rendition settings control JPEG format, dimensions, quality, color space, and standard export metadata. They do not modify the source photo in the catalog.

## Credentials

The secret access key and session token must be saved with `LrPasswords`. They must never be written to plug-in preferences, source files, diagnostic reports, or logs. See [Security](security.md).
