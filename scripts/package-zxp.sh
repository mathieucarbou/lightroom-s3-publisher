#!/usr/bin/env sh
set -eu

version=${1:-}
platform=${2:-}
if ! printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
	printf '%s\n' 'Usage: package-zxp.sh VERSION (macos|windows)' >&2
	exit 2
fi
case "$platform" in
	macos|windows) ;;
	*) printf '%s\n' 'Platform must be macos or windows' >&2; exit 2 ;;
esac

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
build_dir="$root/build/zxp"
input_dir="$build_dir/input"
bundle="$input_dir/S3Publisher.lrplugin"
base_name="lightroom-s3-publisher-$platform"
zxp="$build_dir/$base_name.zxp"
signer=${ZXPSIGNCMD:-ZXPSignCmd}
certificate=${ZXP_CERTIFICATE_PATH:-}
password=${ZXP_CERTIFICATE_PASSWORD:-}
timestamp_url=${ZXP_TIMESTAMP_URL:-http://time.certum.pl/}

if [ -z "$certificate" ] || [ ! -f "$certificate" ]; then
	printf '%s\n' 'Set ZXP_CERTIFICATE_PATH to a signing certificate (.p12).' >&2
	exit 2
fi
if [ -z "$password" ]; then
	printf '%s\n' 'Set ZXP_CERTIFICATE_PASSWORD to the signing certificate password.' >&2
	exit 2
fi
if ! command -v "$signer" >/dev/null 2>&1 && [ ! -x "$signer" ]; then
	printf '%s\n' 'ZXPSignCmd was not found. Set ZXPSIGNCMD to its executable path.' >&2
	exit 2
fi

rm -rf "$input_dir"
mkdir -p "$bundle"
cp -R "$root/S3Publisher.lrdevplugin/." "$bundle/"
mkdir -p "$bundle/src"
cp "$root"/src/*.lua "$bundle/src/"
cp "$root/LICENSE" "$bundle/LICENSE"
sh "$root/scripts/set-plugin-version.sh" "$version" "$bundle/Info.lua"
sh "$root/scripts/minify-lua.sh" "$bundle"
sed -e "s/@VERSION@/$version/g" -e "s/@PLATFORM@/$platform/g" \
	"$root/packaging/lightroom-s3-publisher.mxi.in" > "$input_dir/$base_name.mxi"
find "$input_dir" \( -name '.DS_Store' -o -name '__MACOSX' \) -prune -exec rm -rf {} +
symlinks=$(find "$input_dir" -type l -print -quit)
if [ -n "$symlinks" ]; then
	printf '%s\n' "ZXP source must not contain symlinks: $symlinks" >&2
	exit 1
fi

mkdir -p "$build_dir"
"$signer" -sign "$input_dir" "$zxp" "$certificate" "$password" -tsa "$timestamp_url"
"$signer" -verify "$zxp"
printf '%s\n' "$zxp"
