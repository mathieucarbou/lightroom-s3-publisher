# Development setup

## Local checks

Install Lua 5.1 and OpenSSL, then run from the repository root:

```sh
sh scripts/check.sh
```

This compiles project Lua files and runs unit cases, including the AWS SigV4 vector. The Adobe SDK compiler in the local SDK can be used if its execution permissions permit it.

## Lightroom iteration

Run `make sync-plugin` after editing modules under `src/`, then load `S3Publisher.lrdevplugin` in Plug-in Manager. You can also run `make package VERSION=1.2.1` and load the isolated `build/package/development-plugin/S3Publisher.lrdevplugin` bundle. Lightroom's SDK calls, UI, HTTP transport, task scheduler, and secure password storage are only available inside Lightroom Classic.

Use **Library → Plug-in Extras → Lightroom S3 Publisher: Run Self-Test** to check the native SHA-256/HMAC implementation, URI encoding, and AWS SigV4 vector. Use **Test connection** in Publish Manager to verify bucket listing with the configured provider credentials.

## S3 integration testing

MinIO is the target for repeatable local API tests. Cloud-provider tests require dedicated test buckets and credentials supplied through CI secrets; they must never touch a photo library or production bucket.

## Packaging

Run `mkdocs build --strict` from the repository root to build the documentation site into `build/mkdocs`.

Run `make package VERSION=1.2.1` to create three ZIP artifacts in `build/package/`:

- `lightroom-s3-publisher-1.2.1.zip`: manual installation; contains a minified `.lrplugin` bundle, README, and MIT `LICENSE`.
- `lightroom-s3-publisher-1.2.1-lrdevplugin.zip`: unminified, self-contained `.lrdevplugin` bundle with the pure Lua modules copied to its root, ready to add in Plug-in Manager for development.
- `lightroom-s3-publisher-1.2.1-lrdev.zip`: development source archive with the plug-in, source, tests, scripts, and documentation.

Packaging requires `zip` and the pinned `luamin` tool (`npm install --global luamin@1.0.4`). Only the user-install bundle is minified; the generated development bundle remains readable. Lightroom resolves `require` modules from within the plug-in bundle, so packaging copies the pure Lua modules from `src/` to the bundle root.

## Signed ZXP packages

Adobe supports ZXP delivery for Lightroom Classic through Creative Cloud Desktop. The Lua plug-in is cross-platform, so each release builds one universal ZXP. Its MXI manifest installs the `S3Publisher.lrplugin` folder into Lightroom's `$modules` directory, and the MXI filename and extension ID match the stable ZXP name. The package is signed once on macOS for Adobe Exchange submission.

To build locally, install Adobe's `ZXPSignCmd` 4.1.3 for the target operating system and `luamin@1.0.4`, then provide a signing certificate and password:

```sh
ZXPSIGNCMD=/path/to/ZXPSignCmd \
ZXP_CERTIFICATE_PATH=/secure/path/publisher.p12 \
ZXP_CERTIFICATE_PASSWORD='...' \
make package-zxp VERSION=1.2.1

ZXPSIGNCMD=/path/to/ZXPSignCmd \
make verify-zxp ZXP_FILE=build/zxp/lightroom-s3-publisher.zxp
```

For a local installation test when the timestamp service is unreachable, set `ZXP_TIMESTAMP_URL=''` to sign without a timestamp. Do not use an un-timestamped package for long-term distribution; a timestamp preserves validity after the signing certificate expires.

### Create the GitHub signing secrets

Download Adobe's macOS `ZXPSignCmd` from [Adobe CEP Resources](https://github.com/Adobe-CEP/CEP-Resources/tree/master/ZXPSignCMD), then run these commands in Bash. Replace `/path/to/ZXPSignCmd` with its actual path. The project name becomes the certificate's common name and a safe directory name. When prompted, enter a strong password and save it in a password manager.

```sh
ZXPSIGNCMD="/path/to/ZXPSignCmd"
chmod +x "$ZXPSIGNCMD"
CERT_ROOT="$HOME/.config/zxp-signing"

printf 'Project name: '
IFS= read -r PROJECT_NAME
test -n "$PROJECT_NAME" || { echo 'Project name is required.' >&2; exit 1; }
PROJECT_SLUG=$(printf '%s' "$PROJECT_NAME" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-')
PROJECT_SLUG=${PROJECT_SLUG#-}
PROJECT_SLUG=${PROJECT_SLUG%-}
test -n "$PROJECT_SLUG" || { echo 'Use a project name with ASCII letters or numbers.' >&2; exit 1; }
CERT_DIR="$CERT_ROOT/$PROJECT_SLUG"
mkdir -p "$CERT_DIR"
chmod 700 "$CERT_DIR"

printf 'Certificate password: '
IFS= read -r -s ZXP_CERT_PASSWORD
printf '\n'

"$ZXPSIGNCMD" -selfSignedCert \
  FR "Nouvelle-Aquitaine" "Mathieu Carbou" "$PROJECT_NAME" \
  "$ZXP_CERT_PASSWORD" "$CERT_DIR/signing-certificate.p12" \
  -validityDays 3650
chmod 600 "$CERT_DIR/signing-certificate.p12"

base64 < "$CERT_DIR/signing-certificate.p12" | tr -d '\n' | pbcopy
unset ZXP_CERT_PASSWORD
```

In the repository's **Settings → Secrets and variables → Actions**, create these repository secrets:

- `ZXP_CERTIFICATE_BASE64`: paste the base64 value now on the clipboard.
- `ZXP_CERTIFICATE_PASSWORD`: enter the password used to create the certificate.

The base64 value is an encoding, not encryption; treat it and the `.p12` as sensitive. Keep the `.p12` file and password backed up securely, and use the same certificate for future releases. Never commit or send either value in chat. The `Build` workflow runs on pushes, pull requests, manual dispatches, and `v*` tags. It runs syntax and unit checks, builds the documentation, packages the three ZIPs, and uploads them as workflow artifacts so they can be downloaded from the Actions run. On version tags in the upstream repository, it also builds, signs, verifies, and uploads macOS and Windows ZXP artifacts. The separate `Release` workflow downloads the artifacts from the successful tagged Build run and publishes them to GitHub Releases. Missing signing secrets fail the tagged Build, so no incomplete release is published.

The Adobe Exchange submission itself remains a manual publisher-portal step. Adobe's guides: [Lightroom Classic ZXP support](https://blog.developer.adobe.com/en/publish/2022/07/lightroom-classic-plugin-support-for-the-adobe-exchange-for-creative-cloud), [submission and review](https://developer.adobe.com/developer-distribution/creative-cloud/docs/guides/submission/overview), [ZXPSignCmd packaging and signing guide](https://github.com/Adobe-CEP/Getting-Started-guides/tree/master/Package%20Distribute%20Install), and [Adobe ZXPSignCmd downloads](https://github.com/Adobe-CEP/CEP-Resources/tree/master/ZXPSignCMD).
