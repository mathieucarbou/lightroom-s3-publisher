# Publishing photos

## Collections and object keys

The Publish Services panel is the Lightroom-native interface for creating a publishing connection and organizing published collections. Published collection sets map to nested object-key prefixes. A photo's object key is recorded as its Lightroom remote photo ID so that later republication targets the same object.

Each photo uses a stable Lightroom local identifier in its object-key directory, so replacing a rendition keeps the same key. The object prefix and public URL are configured independently. For example, `Portfolio/France/Coast/photo-123/image.jpg` may be served from the equivalent path under `https://images.example.com/`.

## Incremental updates

Lightroom queues new photos and photos edited in the Library or Develop module as **New Photos To Publish** or **Modified Photos To Republish**. Built-in metadata changes are also configured to trigger republication. The plug-in uploads each rendered rendition and records its remote object key and URL with Lightroom. A successful re-publication replaces the object at the recorded key. Failed uploads remain visible as publish failures for retry.

## Deletions

When a photo is removed from a published collection, Lightroom marks it **Deleted Photos To Remove**. On the next Publish, the plug-in deletes the corresponding S3 object and thumbnail, updates the collection manifest, and confirms each successful deletion back to Lightroom. If a photo is deleted from the catalog, the plug-in tells Lightroom to remove its published copy as well. Bucket versioning or object lock policies may affect whether a remote deletion is permanent.

The plug-in follows Lightroom's publish queues; it does not scan the bucket for changes made directly in S3. If an object is removed or replaced outside Lightroom, that change is not automatically reconciled with the catalog.

## Metadata, manifests, and ordering

The optional metadata setting writes selected IPTC-style fields as S3 object metadata. Every published collection gets a `gallery.json` manifest with photo identifiers, filenames, metadata, URLs, thumbnail keys, and Lightroom's custom photo order. When enabled, Lightroom renders a 400-pixel JPEG preview beside each photo by default; the size is configurable. Collection renames and reparenting copy objects to the new prefix and update stored Lightroom identifiers.

The service implementation has not yet been exercised in a live Lightroom session. Verify changes and provider-specific behavior using a disposable bucket before relying on them for an archive.
