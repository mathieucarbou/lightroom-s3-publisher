.PHONY: check lint test sync-plugin package package-zxp verify-zxp

VERSION ?= 1.2.1
ZXP_FILE ?= build/zxp/lightroom-s3-publisher.zxp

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
	sh scripts/package-zxp.sh $(VERSION)

verify-zxp:
	sh scripts/verify-zxp.sh $(ZXP_FILE)
