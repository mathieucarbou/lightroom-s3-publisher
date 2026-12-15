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

The Garage profile targets a local instance. For a remote server, configure a reachable HTTPS endpoint, a TLS reverse proxy if needed, and the region declared in Garage's configuration. HTTP endpoints are only accepted for localhost.

Profiles provide starting values; actual behavior depends on each service's implementation of S3 operations such as `PutObject`, `GetObject`, `HeadObject`, `DeleteObject`, and `ListObjectsV2`. Live compatibility still needs validation with test credentials and a disposable bucket for each provider.

## Provider-specific capabilities

ACLs are not sent by default because some services, including R2, do not support classic S3 ACL behavior. Session tokens, path-style addressing, checksums, and public URLs are configured or handled according to the available capabilities.
