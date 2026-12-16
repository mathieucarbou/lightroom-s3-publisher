# Installation

## Install from a release

Download the latest packages from [GitHub Releases](https://github.com/mathieucarbou/lightroom-s3-publisher/releases). The manual ZIP contains the `.lrplugin` folder; extract it and add that folder in **File → Plug-in Manager → Add**.

The signed ZXP is also published there for Adobe submission. Once the plug-in is available in Adobe's catalog, users can install and update it through Creative Cloud Desktop. The ZXP's MXI manifest installs the `.lrplugin` bundle in Lightroom Classic's Modules folder.

## Development installation

1. Clone this repository or download its source archive.
2. From the repository root, run `make sync-plugin` after editing modules under `src/`.
3. In Lightroom Classic, choose **File → Plug-in Manager**.
4. Click **Add** and select `S3Publisher.lrdevplugin`.
5. Confirm the plug-in loads without an error.

The checked-in development bundle contains readable Lua modules at its root. `make check` detects stale copies after source edits. `make package VERSION=1.0.0` also creates an isolated `.lrdevplugin` bundle for development; end users should install the ZXP or the ZIP containing the `.lrplugin` bundle.

## Requirements

- Adobe Lightroom Classic with Publish Services support.
- An S3-compatible bucket and credentials with object read, write, list, and delete permissions.
- A public base URL or CDN URL if visitors need direct links to published images.

The Adobe SDK is not required by plug-in users. The local SDK copy in this development checkout is not distributed.

## Validation status

The plugin implementation and automated core checks are in place, but the full Lightroom GUI workflow and live provider connections have not been verified in this environment. Validate it with a test catalog and a disposable bucket before publishing an archive you rely on.
