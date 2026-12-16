We are starting an open-source project:

Repository: https://github.com/mathieucarbou/lightroom-s3-publisher

Local workspace:
`/Users/mat/Data/Workspace/me/lightroom-s3-publisher`

The Lightroom Classic SDK is optional local reference material. If present, keep it under the ignored `SDK/` directory; it is not required for normal development, checks, or packaging and must not be included in Git or release archives.

## Goal

Develop a cross-platform Adobe Lightroom Classic Publish Service plugin that publishes photographs directly to S3-compatible object storage.

The project is open source under the MIT license.

## Architecture requirements

- Lua plugin using the Lightroom Classic SDK.
- Native Lightroom Publish Service, not just an export plugin.
- Generic S3 client using AWS Signature Version 4.
- No mandatory external executable, Cloudflare Worker or backend service at plug-in runtime.
- Provide presets for Cloudflare R2, Backblaze B2, Wasabi, Scaleway Object Storage, DigitalOcean Spaces, Amazon S3, MinIO, Garage and custom S3 endpoints.
- Provider-specific configuration without duplicating S3 client logic.
- Support publication, republication, remote deletion, smart published collections and nested gallery hierarchies.
- Publish a primary file in the Lightroom-selected format (default `ORIGINAL`) and any selected responsive JPEG variants: 640 px, HD 1280 px, Full HD 1920 px, 2K 2048 px, 4K 3840 px and 8K 7680 px maximum long edge. Do not enlarge smaller photos.
- Keep Lightroom's standard file naming, format, resizing, sharpening, metadata, and watermark settings available; support video export when enabled in Lightroom, publishing video renditions without photo variants.
- Keep each photo's available primary file and variants in its collection's S3 `gallery.json` manifest; update the inventory when a photo is republished, and preserve it for unchanged photos.
- Keep cloud credentials out of source control and diagnostic logs.
- Separate pure Lua business logic from Lightroom SDK adapters.
- Keep unit tests runnable outside Lightroom; add integration coverage against S3-compatible services when a local service or dedicated test credentials are available.
- GitHub Actions for linting, tests and packaging.

## Current scope

Implement the complete native S3 Publish Service described above, including the Lightroom integration, incremental publication and deletion, nested collections, metadata, per-photo responsive rendition manifests, provider configuration, error handling, self-test, packaging, documentation, and CI. The earlier bootstrap-only scope is superseded. Validate behavior in Lightroom Classic and with S3-compatible providers wherever the local environment permits; clearly document any runtime checks that require a live Lightroom session or credentials.

Preserve the MIT licensing intention, but check the licensing and redistribution restrictions of all third-party dependencies and any local Adobe SDK copy.

Run the available tests and report what was actually verified versus what still requires Lightroom Classic.

## Repository layout and conventions

- `S3Publisher.lrdevplugin/` is the loadable Lightroom development plug-in. Pure Lua modules from `src/` are mirrored at its root because Lightroom resolves toolkit `require` modules from within the plug-in bundle; run `make sync-plugin` after editing `src/`, and `make check` detects stale copies. Packaging also copies these modules into generated bundles.
- Keep code that can run without Lightroom in `src/`; Lightroom SDK imports belong in the plug-in or adapter layer.
- Keep `mkdocs.yml` and `requirements.txt` at the repository root; the documentation pages and theme assets live in `doc/`.
- The public documentation URL is `https://mathieu.carbou.me/lightroom-s3-publisher/`; `mkdocs.yml` sets it as `site_url` and `.github/workflows/website.yml` deploys the site through GitHub Pages.
- Use Lua syntax compatible with Lightroom's Lua runtime. Avoid external executables and third-party Lua modules until their runtime and license fit are verified.
- Keep secrets out of preferences, source files, fixtures, and logs. Use Lightroom's `LrPasswords` API for secret storage once credential handling is implemented.
- `LrHttp` network methods must only run inside Lightroom asynchronous tasks. The SDK's `processRenderedPhotos` callback already runs in Lightroom's task context.
- If a local Adobe SDK copy is available, keep it under ignored `SDK/` and out of Git or release distributions unless Adobe's terms have been reviewed. Its 16.0 Readme identifies the API reference and sample plug-ins, and sample source files include Adobe-specific redistribution notices.
- `scripts/check.sh` performs Lua syntax and unit checks; `.github/workflows/build.yml` runs those checks, packages and uploads the ZIPs, builds MkDocs in strict mode, and creates signed ZXP artifacts for version tags.
- `.github/workflows/release.yml` only downloads artifacts from the successful tagged Build run and publishes them to GitHub Releases. ZXP packages use Adobe ZXPSignCmd and a platform-specific MXI manifest; the `.p12` signing certificate and password are GitHub Actions secrets only.

## SDK inspection notes

- Local SDK: Lightroom Classic SDK 16.0, build `202611041403-7ac14c66`.
- The SDK's Flickr sample implements a Publish Service by declaring `LrExportServiceProvider` in `Info.lua`; its publish provider returns the Publish Service callbacks and builds on the export provider. This is the reference for the later native Publish Service implementation.
- The implementation calls `LrPhoto:requestJpegThumbnail`, which is available from Lightroom SDK 5.0; keep `LrSdkMinimumVersion` at 5.0 or higher.
- `LrHttp` supports GET, POST with a caller-selected HTTP method, and multipart POST. Its POST body can be a callback that supplies chunks (supported since Lightroom 4.1), so the adapter streams rendered files through a signed PUT. Validate this path in Lightroom Classic before release.
- `LrHttp` network methods must be called in an asynchronous task; the API reference specifically documents `postAsyncTaskWithContext` for `LrHttp.post`. Network errors can return `nil` plus an error-information table.
- `LrDigest` provides SHA-256 and SHA-512 digest factories plus HMAC initialization, returning both hexadecimal and binary digests. This is sufficient for the SigV4 core without bundling a crypto dependency; use an adapter so the core remains testable outside Lightroom.
- The pure `SigV4` module accepts an injected crypto adapter; `LrDigestCrypto.lua` binds it to Lightroom's native SHA-256/HMAC APIs. Its canonicalization and signing flow is checked against AWS's published S3 header-authentication example using OpenSSL as the test oracle.
- `Uri` percent-encodes UTF-8 bytes and sorts encoded query parameters. Do not normalize object key path segments; S3 treats repeated slashes as part of the key.
- `LrTasks.startAsyncTask` starts asynchronous work; rendered-photo processing callbacks are already invoked in Lightroom's task context.
- `LrExportSession` can render additional JPEG variants from the current photo and Lightroom export settings inside the asynchronous publish callback; use its standard image-sizing settings and clean up each temporary rendition after upload.
- `LrPasswords.store` and `LrPasswords.retrieve` protect string secrets using OS-provided services and scope keys by plug-in ID.
- An optional local SDK copy can provide a Lua compiler and HTML API documentation, but project checks and release packaging use their configured tools and do not require the SDK. Never include the SDK in project distributions.

## Testing strategy

- Keep pure Lua logic testable in the system Lua interpreter without Lightroom.
- Run `scripts/check.sh` before submitting changes. It compiles project Lua files and runs the dependency-free test runner.
- Lightroom plug-in loading, Publish Manager behavior, thumbnail callbacks, network calls, and protected credential storage require verification in Lightroom Classic.
- Use local S3-compatible services for repeatable integration coverage and dedicated disposable buckets for cloud checks.
