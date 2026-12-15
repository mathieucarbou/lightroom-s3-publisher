#!/usr/bin/env sh
set -eu

zxp=${1:-}
signer=${ZXPSIGNCMD:-ZXPSignCmd}
if [ -z "$zxp" ] || [ ! -f "$zxp" ]; then
	printf '%s\n' 'Usage: verify-zxp.sh PATH_TO_ZXP' >&2
	exit 2
fi
if ! command -v "$signer" >/dev/null 2>&1 && [ ! -x "$signer" ]; then
	printf '%s\n' 'ZXPSignCmd was not found. Set ZXPSIGNCMD to its executable path.' >&2
	exit 2
fi
"$signer" -verify "$zxp"
