# Security

## Credentials

- Store secret access keys and temporary session tokens with Lightroom's `LrPasswords` API.
- Never log credentials, authorization headers, signing keys, or full signed URLs.
- Use HTTPS for all provider endpoints.
- Use a bucket-scoped key with only the permissions needed by the plug-in.
- Redact access key IDs and account-specific endpoints from screenshots before publishing them.

## Diagnostics

Diagnostic output may include provider name, endpoint host, bucket, HTTP status, and request ID. It must redact the secret key, session token, `Authorization`, and any URL query parameters containing credentials or signatures.

## SDK and third-party code

The bundled Adobe SDK is development reference material and is excluded from Git. Third-party dependencies must have a compatible license and a reason to exist before they are added. The MIT project license does not change Adobe's SDK terms.
