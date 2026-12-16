# Architecture

The plug-in separates Lightroom callbacks, the HTTP adapter, and storage logic.

```mermaid
flowchart LR
  LR[Lightroom Classic Publish Service] --> PS[Publish and rendition adapter]
  PS --> S3[S3 client]
  S3 --> SIG[SigV4 signer]
  S3 --> HTTP[LrHttp adapter]
  SIG --> DIG[LrDigest adapter]
  S3 --> OBJ[S3-compatible endpoint]
  PS --> PASS[LrPasswords credential store]
```

## Core modules

- `src/Config.lua`: validates connection settings without Lightroom APIs.
- `src/Uri.lua`: encodes UTF-8 object-key bytes and canonical query parameters.
- `src/SigV4.lua`: canonical request construction, credential scope, and signature assembly through an injected crypto API.
- `src/VariantPresets.lua`: defines responsive size choices, quality bounds, and expected output dimensions.
- `src/MimeTypes.lua`: maps rendered master file extensions to S3 content types.
- `S3Publisher.lrdevplugin/LrDigestCrypto.lua`: connects the signer to Lightroom's SHA-256 and HMAC-SHA-256 factories.
- The Lightroom provider and HTTP adapter bridge Publish Service callbacks to the testable S3 client.

## Published photo layout

Each Lightroom photo has one primary object using the format chosen in Lightroom's export settings. Selected responsive JPEG renditions live beside it in a `variants/` directory. The collection's `gallery.json` manifest records the primary object and the exact variants published for each photo. Republishing updates that photo's objects and manifest entry; the manifest is read before updates so unchanged photos keep their own available-size list.

## Request signing

The signer normalizes and sorts signed headers, uses the configured region and `s3` service scope, and accepts an already encoded canonical path and query. AWS's published S3 authorization-header vector is part of the local test suite.

## Lightroom constraints

`LrHttp` operations run in Lightroom's cooperative asynchronous task context. Its `post` API accepts a custom method and a chunk-producing body callback, which may be used for streamed `PUT` requests. The transport must be validated in Lightroom Classic before declaring provider compatibility.
