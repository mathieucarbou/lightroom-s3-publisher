#!/usr/bin/env sh
set -eu

version=${1:-}
file=${2:-}
if ! printf '%s\n' "$version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || [ ! -f "$file" ]; then
	printf '%s\n' 'Usage: set-plugin-version.sh MAJOR.MINOR.PATCH Info.lua' >&2
	exit 2
fi
major=${version%%.*}
rest=${version#*.}
minor=${rest%%.*}
revision=${rest#*.}
sed -E "s/VERSION = \{ major = [0-9]+, minor = [0-9]+, revision = [0-9]+, build = 'dev' \}/VERSION = { major = $major, minor = $minor, revision = $revision, build = 'release' }/" \
	"$file" > "$file.tmp"
mv "$file.tmp" "$file"
