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
| Responsive JPEG variants | Select any combination of 640 px, HD (1280 px), Full HD (1920 px), 2K (2048 px), 4K (3840 px), and 8K (7680 px) maximum long-edge sizes. |
| Variant JPEG quality | JPEG quality used for generated web variants; defaults to 90%. |

R2, Backblaze B2, Wasabi, Scaleway, DigitalOcean Spaces, AWS, MinIO, Garage, and custom profiles prefill endpoint, region, and addressing defaults. Edit these values when your provider requires a different configuration. See [S3-compatible providers](providers.md) for the defaults and region notes.

## Lightroom export settings

The main rendition uses Lightroom's export settings. New publish services default to **Original**; the format, color space, quality, resizing, metadata, sharpening, and watermark controls remain available. Choose **Original** when the primary object should be the camera-original file. Lightroom enables or disables dependent controls according to the selected format and parent checkbox; for example, resize dimensions become editable after **Resize to Fit** is checked. Existing services keep their saved settings, so choose the desired format in their File Settings when needed.

Video export is enabled. Lightroom's **Include Video Files** option and video format/quality settings determine the video rendition sent to S3. Videos are published as a primary object and are not given the photo-specific JPEG variants.

Each selected size is an independent choice. The default service selects the 640 px, HD, and Full HD sizes; 2K, 4K, and 8K are opt-in to limit storage use. Changing these choices updates variants when a photo is published or republished; photos not queued by Lightroom retain their existing variants until republished.

## Credentials

The secret access key and session token must be saved with `LrPasswords`. They must never be written to plug-in preferences, source files, diagnostic reports, or logs. See [Security](security.md).
