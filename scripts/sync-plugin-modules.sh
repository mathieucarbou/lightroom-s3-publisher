#!/usr/bin/env sh
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cp "$root"/src/*.lua "$root/S3Publisher.lrdevplugin/"
printf '%s\n' 'Synchronized pure Lua modules into S3Publisher.lrdevplugin.'
