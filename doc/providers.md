# S3-compatible providers

The client signs requests with AWS Signature Version 4. Provider profiles prefill the endpoint, signing region, and addressing mode; these values remain editable in Lightroom. A profile configures the client, but does not by itself prove production interoperability.

| Provider | Default endpoint | Signing region | Addressing |
| --- | --- | --- | --- |
| Cloudflare R2 | `https://<account-id>.r2.cloudflarestorage.com` | `auto` | Path-style |
| Backblaze B2 | `https://s3.eu-central-003.backblazeb2.com` | `eu-central-003` | Path-style |
| Wasabi | `https://s3.eu-west-2.wasabisys.com` | `eu-west-2` | Path-style |
| Scaleway Object Storage | `https://s3.fr-par.scw.cloud` | `fr-par` | Virtual-host |
| DigitalOcean Spaces | `https://nyc3.digitaloceanspaces.com` | `us-east-1` | Virtual-host |
| Amazon S3 | `https://s3.us-east-1.amazonaws.com` | `us-east-1` | Virtual-host |
| MinIO | `http://127.0.0.1:9000` | `us-east-1` | Path-style |
| Garage | `http://127.0.0.1:3900` | `garage` | Path-style |
| Custom S3 endpoint | `https://storage.example.com` | `us-east-1` | Path-style |

The Backblaze B2, Wasabi, and Scaleway presets use European endpoints. Select the actual endpoint and region for your bucket before publishing. For DigitalOcean Spaces, the endpoint must use the Space's actual region; `us-east-1` is the signing region shown in DigitalOcean's AWS SDK example.

## Configure Cloudflare R2

1. In the Cloudflare dashboard, open **Storage & databases → R2 Object Storage**. Create a bucket, or select the bucket you want to use.

   ![Cloudflare dashboard navigation to R2 Object Storage](assets/images/cloudflare-r2-navigation.png)

   ![R2 Object Storage bucket list](assets/images/cloudflare-r2-buckets.png)

2. Open that bucket's **Settings** and copy the **S3 API** URL shown under General. This plug-in accepts the full bucket-specific URL displayed there, including its trailing bucket path. The endpoint parser recognizes that path and does not append the bucket a second time.

   ![Cloudflare R2 bucket settings with the account URL and custom domain redacted](assets/images/cloudflare-r2-settings-redacted.png)

3. Create an R2 API token with **Object Read & Write** permission, scoped to this bucket where possible. Copy its **Access Key ID** and **Secret Access Key** when Cloudflare displays them; the secret cannot be viewed again later. Cloudflare's [R2 authentication guide](https://developers.cloudflare.com/r2/api/tokens/) describes token creation and permissions.

4. In Lightroom Classic, create or edit an **S3 Compatible Storage** Publish Service and select **Cloudflare R2**. Enter the bucket name and credentials. Paste the copied **S3 API** URL into **Endpoint**, keep **Region** set to `auto`, and leave **Use path-style addressing** enabled. Use **Test connection** before saving.

The S3 API endpoint is for plug-in requests; it is separate from a custom public domain used by visitors. Leave **Public Base URL** empty unless you have deliberately configured a public bucket URL or custom domain. Do not paste the custom domain into **Endpoint**. Cloudflare's [R2 S3 guide](https://developers.cloudflare.com/r2/get-started/s3/) documents the endpoint and credentials.

The Garage profile targets a local instance. For a remote server, configure a reachable HTTPS endpoint, a TLS reverse proxy if needed, and the region declared in Garage's configuration. HTTP endpoints are only accepted for localhost.

Profiles provide starting values; actual behavior depends on each service's implementation of S3 operations such as `PutObject`, `GetObject`, `HeadObject`, `DeleteObject`, and `ListObjectsV2`. Live compatibility still needs validation with test credentials and a disposable bucket for each provider.

## Provider-specific capabilities

ACLs are not sent by default because some services, including R2, do not support classic S3 ACL behavior. Session tokens, path-style addressing, checksums, and public URLs are configured or handled according to the available capabilities.
