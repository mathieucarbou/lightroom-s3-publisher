# Installation

## Install from a release

Download the signed `lightroom-s3-publisher.zxp` from [GitHub Releases](https://github.com/mathieucarbou/lightroom-s3-publisher/releases) or Adobe Exchange. Install the ZXP with Adobe's [Unified Plugin Installer Agent (UPIA)](https://helpx.adobe.com/creative-cloud/apps/integration-with-other-apps/manage-plugins/install-plugins-using-upia-tool.html). Keep the file in Downloads for the commands below, or substitute its actual path.

**macOS:** Open Terminal and run:

```sh
"/Library/Application Support/Adobe/Adobe Desktop Common/RemoteComponents/UPI/UnifiedPluginInstallerAgent/UnifiedPluginInstallerAgent.app/Contents/MacOS/UnifiedPluginInstallerAgent" \
  --install "$HOME/Downloads/lightroom-s3-publisher.zxp"
```

**Windows:** Open Command Prompt and run:

```bat
"C:\Program Files\Common Files\Adobe\Adobe Desktop Common\RemoteComponents\UPI\UnifiedPluginInstallerAgent\UnifiedPluginInstallerAgent.exe" /install "%USERPROFILE%\Downloads\lightroom-s3-publisher.zxp"
```

Alternatively, download the versioned manual-install ZIP from GitHub Releases and extract it. In Lightroom Classic, choose **File → Plug-in Manager → Add** and select the `.lrplugin` folder inside the extracted ZIP. UPIA installs the `.zxp`, not the ZIP.

After installation, open **File → Plug-in Manager** in Lightroom Classic and confirm that **Lightroom S3 Publisher** is enabled. If it does not appear, restart Lightroom Classic and check Plug-in Manager again.

## Development installation

1. Clone this repository or download its source archive.
2. From the repository root, run `make sync-plugin` after editing modules under `src/`.
3. In Lightroom Classic, choose **File → Plug-in Manager**.
4. Click **Add** and select `S3Publisher.lrdevplugin`.
5. Confirm the plug-in loads without an error.

The checked-in development bundle contains readable Lua modules at its root. `make check` detects stale copies after source edits. `make package VERSION=1.0.1` also creates an isolated `.lrdevplugin` bundle for development; end users should install the ZXP or the ZIP containing the `.lrplugin` bundle.

After installation, select **Lightroom S3 Publisher** in Plug-in Manager and confirm that it is enabled. Developers can use **Reload Plug-in** after changing the local development bundle. The screenshot below has its local path redacted.

![Lightroom S3 Publisher enabled in Plug-in Manager](assets/images/plugin-manager.png)

## Requirements

- Adobe Lightroom Classic with Publish Services support.
- An S3-compatible bucket and credentials with object read, write, list, and delete permissions.
- A public base URL or CDN URL if visitors need direct links to published images.

The Adobe SDK is not required by plug-in users. The local SDK copy in this development checkout is not distributed.

## Validation status

The plug-in was loaded in Lightroom Classic, and metadata manifests were rebuilt and read back from Cloudflare R2. Sync all, Update all variants, other provider connections, and the complete export-settings workflow still need live validation before relying on them for an archive.
