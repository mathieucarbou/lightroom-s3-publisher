#!/usr/bin/env sh
set -eu

if ! command -v luac >/dev/null 2>&1; then
	printf '%s\n' 'luac is required for syntax checks' >&2
	exit 1
fi
if ! command -v lua >/dev/null 2>&1; then
	printf '%s\n' 'lua is required for unit checks' >&2
	exit 1
fi
if ! command -v openssl >/dev/null 2>&1; then
	printf '%s\n' 'openssl is required for the AWS SigV4 vector check' >&2
	exit 1
fi

for source in src/*.lua; do
	module=${source##*/}
	if ! cmp -s "$source" "S3Publisher.lrdevplugin/$module"; then
		printf 'Plug-in module is out of sync: %s (run make sync-plugin)\n' "$module" >&2
		exit 1
	fi
done

find S3Publisher.lrdevplugin src tests -type f -name '*.lua' -print0 | xargs -0 -n 1 luac -p
lua tests/run.lua
