# Convenience targets for the build host. Nothing here runs on the router.
SCRIPTS := localdns/blocker/*.sh localdns/install/*.sh localdns/bin/*.sh build/dnsmasq/build-static.sh \
           bench/*.sh tests/*.sh République-ER6P-configuration/tools/*.sh

.PHONY: help lint test binary check-binary
help:
	@echo "make lint          bash -n and shellcheck on every script"
	@echo "make test          updater and sanitizer test suites (DNSMASQ_TEST_BIN=/usr/sbin/dnsmasq adds the apply tests)"
	@echo "make binary        cross-build localdns/dist/dnsmasq-<version>-mips-static from the pinned upstream commit"
	@echo "make check-binary  verify the checksum of the built binary"

lint:
	for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done
	shellcheck -S warning -x $(SCRIPTS)

test:
	tests/test-updater.sh
	République-ER6P-configuration/tools/test-sanitize.sh

binary:
	build/dnsmasq/build-static.sh

check-binary:
	cd localdns/dist && sha256sum -c dnsmasq-*-mips-static.sha256
