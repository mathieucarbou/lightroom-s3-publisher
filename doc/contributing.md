# Contributing

## Before opening a change

1. Keep Lightroom SDK calls behind the plug-in adapter layer.
2. Add or update tests for pure Lua logic.
3. Run `sh scripts/check.sh`.
4. Do not add credentials, catalog data, rendered photos, or the Adobe SDK to Git.

## Compatibility changes

Provider-specific behavior belongs in provider capabilities or configuration. Keep S3 request logic shared and add contract coverage for each behavior that matters to the provider.

## Reporting issues

Include Lightroom Classic and macOS/Windows versions, provider profile, S3-compatible endpoint type, operation, status code, and a redacted diagnostic log. Never attach credentials or signed authorization headers.
