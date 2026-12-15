#!/usr/bin/env sh
set -eu

version=${1:-1.0.0}
if ! printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
	printf '%s\n' 'Version must use MAJOR.MINOR.PATCH, for example 1.0.0' >&2
	exit 2
fi
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
if ! command -v zip >/dev/null 2>&1; then
	printf '%s\n' 'zip is required to create package archives.' >&2
	exit 2
fi
build_dir="$root/build/package"
bundle="$build_dir/lightroom-s3-publisher.lrplugin"
install_archive="$build_dir/lightroom-s3-publisher-$version.zip"
dev_plugin_archive="$build_dir/lightroom-s3-publisher-$version-lrdevplugin.zip"
dev_source_archive="$build_dir/lightroom-s3-publisher-$version-lrdev.zip"

rm -rf "$build_dir"
mkdir -p "$bundle/src"
printf '%s\n' 'Preparing the user-install plug-in bundle...'
cp -R "$root/S3Publisher.lrdevplugin/." "$bundle/"
cp "$root"/src/*.lua "$bundle/src/"
cp "$root/LICENSE" "$build_dir/LICENSE"
cp "$root/LICENSE" "$bundle/LICENSE"
cp "$root/README.md" "$build_dir/README.md"
sh "$root/scripts/set-plugin-version.sh" "$version" "$bundle/Info.lua"
printf '%s\n' 'Minifying the user-install bundle...'
sh "$root/scripts/minify-lua.sh" "$bundle"
(
	cd "$build_dir"
	printf '%s\n' 'Creating the user-install ZIP...'
	zip -qr "$install_archive" "lightroom-s3-publisher.lrplugin" LICENSE README.md
)

dev_plugin_root="$build_dir/development-plugin"
mkdir -p "$dev_plugin_root/S3Publisher.lrdevplugin" "$dev_plugin_root/src"
printf '%s\n' 'Preparing the development plug-in bundle...'
cp -R "$root/S3Publisher.lrdevplugin/." "$dev_plugin_root/S3Publisher.lrdevplugin/"
cp "$root"/src/*.lua "$dev_plugin_root/src/"
sh "$root/scripts/set-plugin-version.sh" "$version" "$dev_plugin_root/S3Publisher.lrdevplugin/Info.lua"
(
	cd "$dev_plugin_root"
	printf '%s\n' 'Creating the development plug-in ZIP...'
	zip -qr "$dev_plugin_archive" S3Publisher.lrdevplugin src
)

dev_source_root="$build_dir/development-source/lightroom-s3-publisher"
mkdir -p "$dev_source_root"
printf '%s\n' 'Preparing the development source archive...'
cp -R "$root/S3Publisher.lrdevplugin" "$root/src" "$root/tests" "$root/doc" "$dev_source_root/"
cp "$root"/README.md "$root"/LICENSE "$root"/Makefile "$dev_source_root/"
cp "$root/mkdocs.yml" "$root/requirements.txt" "$root/.gitignore" "$dev_source_root/"
cp -R "$root/scripts" "$root/packaging" "$root/.github" "$dev_source_root/"
rm -f "$dev_source_root/doc/Alternative à Smugmug.pdf"
rm -rf "$dev_source_root/doc/site"
sh "$root/scripts/set-plugin-version.sh" "$version" "$dev_source_root/S3Publisher.lrdevplugin/Info.lua"
(
	cd "$build_dir/development-source"
	printf '%s\n' 'Creating the development source ZIP...'
	zip -qr "$dev_source_archive" lightroom-s3-publisher
)

printf '%s\n' "$install_archive" "$dev_plugin_archive" "$dev_source_archive"
