# Publishing photos

## Galleries and object keys

The Publish Services panel is the Lightroom-native interface for creating a publishing connection and organizing galleries. Regular and smart published collections are supported. Collection sets form the folder hierarchy: each set and gallery maps to a nested S3 key prefix, and a photo's object key is recorded as its Lightroom remote photo ID so later republication replaces the same object.

Lightroom evaluates smart-gallery rules and maintains their membership queues. New matches appear as photos to publish; photos that leave a published smart gallery appear in Lightroom's removal queue and are deleted from S3 when you publish those removals.

Each photo uses a stable Lightroom local identifier in its object-key directory, so replacing a rendition keeps the same key. The object prefix and public URL are configured independently. For example, `Portfolio/France/Coast/photo-123/image.jpg` may be served from the equivalent path under `https://images.example.com/`.

## Incremental updates

Lightroom queues new photos and photos edited in the Library or Develop module as **New Photos To Publish** or **Modified Photos To Republish**. Built-in metadata changes are also configured to trigger republication. The plug-in uploads each rendered rendition and records its remote object key and URL with Lightroom. A successful re-publication replaces the object at the recorded key. Failed uploads remain visible as publish failures for retry.

## Deletions

When a photo is removed from a published collection, Lightroom marks it **Deleted Photos To Remove**. On the next Publish, the plug-in deletes the main object and all generated variants, updates the collection manifest, and confirms each successful deletion back to Lightroom. Deleting a source photo from the catalog uses Lightroom's confirmation dialog before its published S3 copy is removed. Bucket versioning or object lock policies may affect whether a remote deletion is permanent.

The plug-in follows Lightroom's publish queues by default. Publisher settings also offer explicit **Sync all**, **Update all metadata**, and **Update all variants** actions for reconciling existing objects and manifests; see [configuration](configuration.md#maintenance-actions) for their scope and deletion behavior.

Collection renames and moves run asynchronously and appear in Lightroom's progress list with captions for listing, copying, manifest updates, Lightroom path updates, and cleanup. You can continue working while the move runs.

## Metadata, manifests, and ordering

The optional metadata setting writes selected IPTC-style fields as S3 object metadata. Every published collection gets a `gallery.json` manifest with the main object, its media type, content type and URL, selected JPEG variant keys and URLs, photo metadata, and Lightroom's custom order. A `collections.json` file at the configured object prefix root describes the nested collection-set, regular collection, and smart collection hierarchy and points to each gallery manifest. Older clients can continue using the top-level `url`, `thumbnailKey`, and `thumbnailUrl` aliases; for photos, the thumbnail aliases point to the 640-pixel variant when selected. The main object uses Lightroom's selected export format. Generated photo variants are Lightroom-rendered, sRGB JPEGs stored alongside it under `variants/` (for example, `variants/fhd.jpg`). Videos are copied from their original catalog file to S3 without image rendering or conversion; the plug-in creates no video thumbnail or responsive JPEG variants. Sync all also removes any leftover fixed thumbnail object for a published video.

Each photo entry has an `original` object and a `variants` array. It also includes optional `title`, `description`, `keywords` (an array), and `dateTaken` fields when Lightroom provides them, plus an `updatedAt` UTC timestamp. A variant entry carries its stable size ID, maximum long edge, actual expected dimensions when Lightroom reports them, S3 object key, and public URL when configured. A website can read this list to build `<picture>` or `srcset` markup without guessing which sizes exist for a particular photo.

The service offers independent 640 px, HD, Full HD, 2K, 4K, and 8K long-edge variants. It does not upscale smaller photos. On republication, it uploads the selected sizes, removes sizes that were deselected, and updates that photo's entry in `gallery.json`. Renaming or moving a regular or smart published collection copies its main files and variants, rewrites manifest keys and URLs, and updates stored Lightroom identifiers. This also applies when a collection is moved between gallery folders. If a previous attempt left the same gallery at the destination, the plug-in can resume the move when the destination manifest contains the same photo IDs and primary keys; stale objects inside that matching gallery are removed after the move succeeds. A destination belonging to a different gallery, or unrelated destination content, stops the move to avoid overwriting it. If S3 refuses cleanup after a successful move, Lightroom displays a warning and old objects may remain.

The primary upload flow and the metadata-manifest rebuild have been exercised in Lightroom Classic against Cloudflare R2. Sync all, Update all variants, and provider-specific behavior still need live validation with disposable buckets before relying on them for an archive.
