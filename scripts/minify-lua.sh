#!/usr/bin/env sh
set -eu

if [ "$#" -ne 1 ] || [ ! -d "$1" ]; then
	printf '%s\n' 'Usage: minify-lua.sh DIRECTORY' >&2
	exit 2
fi
if ! command -v luamin >/dev/null 2>&1; then
	printf '%s\n' 'luamin is required. Install with: npm install --global luamin@1.0.4' >&2
	exit 2
fi

directory=$1
find "$directory" -type f -name '*.lua' -print | while IFS= read -r file; do
	temp="$file.minified"
	printf 'Minifying %s\n' "$file"
	if ! luamin -c < "$file" > "$temp"; then
		cat "$temp" >&2
		rm -f "$temp"
		printf 'Lua minification failed for %s\n' "$file" >&2
		exit 1
	fi
	mv "$temp" "$file"
done
