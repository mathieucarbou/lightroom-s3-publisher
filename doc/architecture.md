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

Each Lightroom photo can publish an Original rendition using Lightroom's selected export settings and selected responsive JPEG renditions stored beside it in a `variants/` directory. Original remains at the existing root object key for compatibility and is also listed in the manifest's `variants` array. The Original option defaults on for existing services. If it is turned off, the root object is removed and the manifest's legacy top-level `key` and `url` aliases point to the first selected JPEG variant. Republishing updates the selected objects and manifest entry; maintenance sync reconciles their physical presence.

## Request signing

The signer normalizes and sorts signed headers, uses the configured region and `s3` service scope, and accepts an already encoded canonical path and query. AWS's published S3 authorization-header vector is part of the local test suite.

## Lightroom constraints

`LrHttp` operations run in Lightroom's cooperative asynchronous task context. Its `post` API accepts a custom method and a chunk-producing body callback, which may be used for streamed `PUT` requests. The transport must be validated in Lightroom Classic before declaring provider compatibility.
