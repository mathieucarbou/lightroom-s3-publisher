<div class="lsp-hero" markdown>

![Lightroom S3 Publisher logo](assets/images/s3-publisher.svg){ .lsp-hero-logo }

<div class="lsp-hero-copy" markdown>

<p class="lsp-eyebrow">LIGHTROOM CLASSIC · PUBLISH SERVICE</p>

# Publish photos directly to S3

Send finished Lightroom photos to your S3-compatible storage, including Amazon S3, Cloudflare R2, Backblaze B2, Wasabi, Scaleway, and DigitalOcean Spaces.

[Download releases](https://github.com/mathieucarbou/lightroom-s3-publisher/releases){ .md-button .md-button--primary }
[Installation instructions](installation.md){ .md-button }
[Choose a provider](providers.md){ .md-button }

</div>

</div>

## Built for Lightroom Classic

The plug-in uses Lightroom's native **Publish Services** workflow. Lightroom remains the source of truth for edits and collection membership; the plug-in publishes, updates, and removes exported photos in your bucket.

<div class="grid cards" markdown>

-   **Publish from your catalog**

    Create publish collections in Lightroom and send selected renditions straight to object storage.

-   **Publish incrementally**

    Re-publish changed photos and remove deleted photos from the remote collection.

-   **Use your S3 provider**

    Pick a provider preset or enter a custom endpoint, region, and addressing mode.

-   **Keep credentials protected**

    Store access secrets with Lightroom's protected password API.

</div>

## Project status

The native Publish Service, S3-compatible client, provider profiles, nested collections, per-gallery JSON manifests, and selectable responsive JPEG variants are implemented. Core Lua checks cover request signing and S3 request behavior. Lightroom's additional rendition workflow still needs validation in Lightroom Classic.

## Get started

1. Download the manual `.lrplugin` ZIP from [GitHub Releases](https://github.com/mathieucarbou/lightroom-s3-publisher/releases), or install through Creative Cloud Desktop after Adobe catalog publication.
2. [Configure a Publish Service](configuration.md) with your provider, bucket, and credentials.
3. [Publish and update photos](publishing.md) from the Lightroom Library module.

See the [architecture](architecture.md) and [development setup](development.md) if you want to inspect or contribute to the code. The project is licensed under the [MIT License](https://github.com/mathieucarbou/lightroom-s3-publisher/blob/main/LICENSE).
