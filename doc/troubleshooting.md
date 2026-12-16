# Troubleshooting

## Plug-in does not load

Check Plug-in Manager for the file and line reported by Lightroom. Confirm that the selected directory is a self-contained `S3Publisher.lrdevplugin` bundle containing both `Info.lua` and `ProviderProfiles.lua` at its root. After editing `src/` modules, run `make sync-plugin` before reloading the checked-in bundle. You can also load the generated bundle at `build/package/development-plugin/S3Publisher.lrdevplugin` after running `make package`.

## Authentication fails

Confirm the endpoint, region, access key, secret key, and optional session token. Verify that the credentials have the required bucket permissions and that the computer clock is synchronized to UTC.

## Request signature does not match

Check that the configured signing region matches the provider, that the request host and path use the same addressing style as the signed request, and that endpoint path prefixes and percent-encoding are preserved.

## Upload or deletion fails

Use the HTTP status, S3 error code, and provider request ID from the redacted log. Check bucket policy, object lock, versioning, and provider-specific S3 API support.

## Lightroom-specific failures

`LrHttp` requires Lightroom's asynchronous task context. Include the Lightroom Classic version and redacted plug-in log when reporting an issue.
