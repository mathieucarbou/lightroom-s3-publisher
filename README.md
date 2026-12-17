# Lightroom S3 Publisher

An open-source Adobe Lightroom Classic plug-in for publishing photos to S3-compatible object storage. The project is licensed under MIT; see [LICENSE](LICENSE).

**Documentation:** [mathieu.carbou.me/lightroom-s3-publisher](https://mathieu.carbou.me/lightroom-s3-publisher/)

![](https://mathieu.carbou.me/lightroom-s3-publisher/assets/images/plugin-manager.png) ![](https://mathieu.carbou.me/lightroom-s3-publisher/assets/images/publish-service-settings.png)

## Development status

The repository contains a Lightroom Classic Publish Service with direct S3-compatible uploads, incremental updates, remote deletions, smart galleries, nested gallery hierarchies, JSON manifests, and selectable responsive JPEG variants from 640 px through 8K. The main file follows Lightroom's export format settings; variants are rendered from the current Lightroom edit for use on websites. Provider profiles cover Cloudflare R2, Backblaze B2, Wasabi, Scaleway, DigitalOcean Spaces, Amazon S3, MinIO, Garage, and custom S3 endpoints. Pure-Lua checks cover signing and core request behavior; Lightroom's GUI workflow and live provider behavior still need validation in Lightroom Classic.

## Load in Lightroom Classic

1. Open **File → Plug-in Manager**.
2. From the repository root, run `make sync-plugin` after changing Lua modules under `src/`.
3. Choose **Add** and select `S3Publisher.lrdevplugin`.
4. Confirm that Lightroom lists **Lightroom S3 Publisher** without a plug-in load error.

The checked-in development bundle contains the pure Lua modules at its root because Lightroom resolves toolkit scripts there. `make check` detects stale copies. To load an isolated generated bundle instead, run `make package VERSION=1.0.0` and add `build/package/development-plugin/S3Publisher.lrdevplugin`.

The Lightroom Classic SDK is optional local reference material. If installed, keep it under the ignored `SDK/` directory; development checks and packaging do not require it. Do not include Adobe SDK files in Git or release archives.

## Release packages

Each tagged release provides a manual-install ZIP containing a minified `.lrplugin`, a development `.lrdevplugin` ZIP, a source ZIP, and signed ZXP packages for macOS and Windows. ZXP signing requires the private certificate secrets documented in [development setup](https://github.com/mathieucarbou/lightroom-s3-publisher/blob/main/doc/development.md#signed-zxp-packages).

## Checks

Install Lua 5.1 (the Lightroom SDK generation targeted by the initial plug-in skeleton) and OpenSSL, then run:

```sh
sh scripts/check.sh
```

The checks cover Lua syntax, pure-Lua unit cases, and the published AWS SigV4 header-authentication vector (using OpenSSL as the test oracle). Loading the plug-in, Publish Manager behavior, HTTP behavior, and protected credential storage must still be verified in Lightroom Classic.
