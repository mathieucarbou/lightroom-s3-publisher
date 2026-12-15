# Lightroom S3 Publisher

An open-source Adobe Lightroom Classic plug-in for publishing photos to S3-compatible object storage. The project is licensed under MIT; see [LICENSE](LICENSE).

**Documentation:** [mathieu.carbou.me/lightroom-s3-publisher](https://mathieu.carbou.me/lightroom-s3-publisher/)

## Development status

The repository contains a Lightroom Classic Publish Service with direct S3-compatible uploads, incremental updates, remote deletions, nested collections, JSON gallery manifests, optional JPEG thumbnails, and provider profiles for Cloudflare R2, Backblaze B2, Wasabi, Scaleway, DigitalOcean Spaces, Amazon S3, MinIO, Garage, and custom S3 endpoints. Pure-Lua checks cover signing and core request behavior; Lightroom's GUI workflow and live provider behavior still need validation in Lightroom Classic.

## Load in Lightroom Classic

1. Open **File → Plug-in Manager**.
2. From the repository root, build the local bundles with `make package VERSION=1.0.0`.
3. Choose **Add** and select `build/package/development-plugin/S3Publisher.lrdevplugin`.
4. Confirm that Lightroom lists **Lightroom S3 Publisher** without a plug-in load error.

Lightroom requires plug-in toolkit scripts to be inside the plug-in bundle. The packaging script copies the pure Lua modules from `src/` into the generated bundle root for Lightroom's module loader.

The Lightroom Classic SDK is optional local reference material. If installed, keep it under the ignored `SDK/` directory; development checks and packaging do not require it. Do not include Adobe SDK files in Git or release archives.

## Release packages

Each tagged release provides a manual-install ZIP containing a minified `.lrplugin`, a development `.lrdevplugin` ZIP, a source ZIP, and signed ZXP packages for macOS and Windows. ZXP signing requires the private certificate secrets documented in [development setup](https://github.com/mathieucarbou/lightroom-s3-publisher/blob/main/doc/development.md#signed-zxp-packages).

## Checks

Install Lua 5.1 (the Lightroom SDK generation targeted by the initial plug-in skeleton) and OpenSSL, then run:

```sh
sh scripts/check.sh
```

The checks cover Lua syntax, pure-Lua unit cases, and the published AWS SigV4 header-authentication vector (using OpenSSL as the test oracle). Loading the plug-in, Publish Manager behavior, HTTP behavior, and protected credential storage must still be verified in Lightroom Classic.
