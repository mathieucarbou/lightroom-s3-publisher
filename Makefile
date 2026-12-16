.PHONY: check lint test sync-plugin package package-zxp verify-zxp

VERSION ?= 1.0.0
ZXP_PLATFORM ?= macos
ZXP_FILE ?= build/zxp/lightroom-s3-publisher-$(ZXP_PLATFORM).zxp

check:
	sh scripts/check.sh

lint:
	find S3Publisher.lrdevplugin src tests -type f -name '*.lua' -exec luac -p {} \;

test:
	lua tests/run.lua

sync-plugin:
	sh scripts/sync-plugin-modules.sh

package:
	sh scripts/package.sh $(VERSION)

package-zxp:
	sh scripts/package-zxp.sh $(VERSION) $(ZXP_PLATFORM)

verify-zxp:
	sh scripts/verify-zxp.sh $(ZXP_FILE)
