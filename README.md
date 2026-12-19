# Lightroom S3 Publisher

An open-source Adobe Lightroom Classic plug-in for publishing photos to S3-compatible object storage. The project is licensed under MIT; see [LICENSE](LICENSE).

**Documentation:** [mathieu.carbou.me/lightroom-s3-publisher](https://mathieu.carbou.me/lightroom-s3-publisher/)

![](https://mathieu.carbou.me/lightroom-s3-publisher/assets/images/plugin-manager.png) ![](https://mathieu.carbou.me/lightroom-s3-publisher/assets/images/publish-service-settings.png)

## Development status

The repository contains a Lightroom Classic Publish Service with direct S3-compatible uploads, incremental updates, remote deletions, smart galleries, nested gallery hierarchies, JSON manifests, and selectable responsive JPEG variants from 640 px through 8K. The main file follows Lightroom's export format settings; variants are rendered from the current Lightroom edit for use on websites. Provider profiles cover Cloudflare R2, Backblaze B2, Wasabi, Scaleway, DigitalOcean Spaces, Amazon S3, MinIO, Garage, and custom S3 endpoints. Pure-Lua checks cover signing and core request behavior; Lightroom's GUI workflow and live provider behavior still need validation in Lightroom Classic.

## Install a release

Download the signed `lightroom-s3-publisher.zxp` from the [GitHub Releases](https://github.com/mathieucarbou/lightroom-s3-publisher/releases) page or from Adobe Exchange, then install it with Adobe's Unified Plugin Installer Agent (UPIA). Keep the downloaded file in your Downloads folder, or replace the path below with its actual location.

**macOS** — run this in Terminal:

```sh
"/Library/Application Support/Adobe/Adobe Desktop Common/RemoteComponents/UPI/UnifiedPluginInstallerAgent/UnifiedPluginInstallerAgent.app/Contents/MacOS/UnifiedPluginInstallerAgent" \
  --install "$HOME/Downloads/lightroom-s3-publisher.zxp"
```

**Windows** — run this in Command Prompt (adjust the downloaded file path if needed):

```bat
"C:\Program Files\Common Files\Adobe\Adobe Desktop Common\RemoteComponents\UPI\UnifiedPluginInstallerAgent\UnifiedPluginInstallerAgent.exe" /install "%USERPROFILE%\Downloads\lightroom-s3-publisher.zxp"
```

You can also download the versioned manual-install ZIP from GitHub Releases. Extract it, then in Lightroom Classic open **File → Plug-in Manager → Add** and select the included `.lrplugin` folder. The ZIP is not an input to UPIA; use the `.zxp` for the command-line installation above.

## Development installation

1. Open **File → Plug-in Manager**.
2. From the repository root, run `make sync-plugin` after changing Lua modules under `src/`.
3. Choose **Add** and select `S3Publisher.lrdevplugin`.
4. Confirm that Lightroom lists **Lightroom S3 Publisher** without a plug-in load error.

The checked-in development bundle contains the pure Lua modules at its root because Lightroom resolves toolkit scripts there. `make check` detects stale copies. To load an isolated generated bundle instead, run `make package VERSION=1.2.1` and add `build/package/development-plugin/S3Publisher.lrdevplugin`.

The Lightroom Classic SDK is optional local reference material. If installed, keep it under the ignored `SDK/` directory; development checks and packaging do not require it. Do not include Adobe SDK files in Git or release archives.

## Release packages

Each tagged release provides a manual-install ZIP containing a minified `.lrplugin`, a development `.lrdevplugin` ZIP, a source ZIP, and one signed, cross-platform ZXP package. ZXP signing requires the private certificate secrets documented in [development setup](https://github.com/mathieucarbou/lightroom-s3-publisher/blob/main/doc/development.md#signed-zxp-packages).

## Checks

Install Lua 5.1 (the Lightroom SDK generation targeted by the initial plug-in skeleton) and OpenSSL, then run:

```sh
sh scripts/check.sh
```

The checks cover Lua syntax, pure-Lua unit cases, and the published AWS SigV4 header-authentication vector (using OpenSSL as the test oracle). Loading the plug-in, Publish Manager behavior, HTTP behavior, and protected credential storage must still be verified in Lightroom Classic.
