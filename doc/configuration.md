# Configure a Publish Service

In Lightroom Classic's **Library** module, use the **Publish Services** panel's **+** button to add a publish service and select **S3 Compatible Storage**. Select a provider preset, enter the bucket and access credentials, then use **Test connection** before saving. A preset fills provider defaults; review its endpoint, region, and addressing mode for your account.

The service exposes a provider profile plus editable S3 connection settings.

![S3 Publish Service connection, responsive variants, and maintenance actions. The account-specific endpoint and Access Key ID are redacted.](assets/images/publish-service-settings.png)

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

## Maintenance actions

The S3 maintenance section applies to saved publish services that use the same endpoint, region, bucket, access key ID, addressing style, and object prefix as the settings dialog.

- **Update all metadata** rebuilds each affected `gallery.json` from Lightroom's published collections and photos, then writes `collections.json` at the configured prefix root. It can recreate missing or invalid JSON files. Photo entries include optional title, description, keyword array, capture time, and `updatedAt` timestamp; absent metadata fields are omitted.
- **Sync all** is a one-way Lightroom → S3 reconciliation. It checks every currently published primary file with `HEAD`, and checks selected variants against objects physically listed in S3. Missing primary files and selected variants are restored; variants that are no longer selected (and photo variants for videos) are removed. It rebuilds each non-empty collection's `gallery.json` from Lightroom metadata and rewrites `collections.json`. A published photo with no saved remote ID is uploaded as new and its ID is recorded in the catalog. Existing primary files are not compared by content or overwritten when present. Finally, it lists objects below the configured prefix and asks before deleting objects absent from Lightroom. With an empty prefix, the scope is the whole bucket. If multiple publish services share the same bucket and prefix, Sync all stops and asks for distinct prefixes to avoid deleting another service's files.
- **Update all variants** regenerates the currently selected responsive JPEG variants for published photos and removes variant files whose sizes are no longer selected. It updates the corresponding gallery manifests. Videos are skipped.

Maintenance actions run as Lightroom background tasks through a serial queue, so the configuration window can be closed while they continue. Each accepted action appears in Lightroom's progress list at the top left of the catalog window, including jobs waiting in the queue; the caption shows the collection and photo currently being processed. Closing the configuration window does not cancel them. An identical action for the same endpoint, bucket, access key ID, and prefix is only queued once while running or waiting; other actions are processed sequentially.

The collection index uses a nested `collections` array to represent collection sets and regular or smart collections. Each gallery node includes its S3 prefix and manifest key.

R2, Backblaze B2, Wasabi, Scaleway, DigitalOcean Spaces, AWS, MinIO, Garage, and custom profiles prefill endpoint, region, and addressing defaults. Edit these values when your provider requires a different configuration. See [S3-compatible providers](providers.md) for the defaults and region notes.

## Lightroom export settings

The main rendition uses Lightroom's export settings. New publish services default to **Original**; the format, color space, quality, resizing, metadata, sharpening, and watermark controls remain available. Choose **Original** when the primary object should be the camera-original file. Lightroom enables or disables dependent controls according to the selected format and parent checkbox; for example, resize dimensions become editable after **Resize to Fit** is checked. Existing services keep their saved settings, so choose the desired format in their File Settings when needed.

These are Lightroom's standard export controls. The plug-in keeps them available alongside its S3-specific variant settings.

![Standard Lightroom file naming, video, file format, image sizing, sharpening, metadata, and watermark settings](assets/images/export-settings.png)

Video export is enabled. Lightroom's **Include Video Files** option and video format/quality settings determine the video rendition sent to S3. Videos are published as a primary object and are not given the photo-specific JPEG variants.

Each selected size is an independent choice. The default service selects the 640 px, HD, and Full HD sizes; 2K, 4K, and 8K are opt-in to limit storage use. Changing these choices updates variants when a photo is published or republished; photos not queued by Lightroom retain their existing variants until republished.

## Credentials

The secret access key and session token must be saved with `LrPasswords`. They must never be written to plug-in preferences, source files, diagnostic reports, or logs. See [Security](security.md).
