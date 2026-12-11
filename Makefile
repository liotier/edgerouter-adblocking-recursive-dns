# Convenience targets. Nothing here is needed on the router.
SCRIPTS := blocker/*.sh install/*.sh bin/*.sh dnsmasq/build-static.sh bench/*.sh tests/*.sh

.PHONY: help lint test binary check-binary
help:
	@echo "make lint          bash -n and shellcheck on every script"
	@echo "make test          the updater test suite (set DNSMASQ_TEST_BIN=/usr/sbin/dnsmasq for the apply tests)"
	@echo "make binary        cross-build dist/dnsmasq-blocker-*-mips-static (see docs/building.md)"
	@echo "make check-binary  verify the checksum of the built binary"

lint:
	for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done
	shellcheck -S warning -x $(SCRIPTS)

test:
	tests/test-updater.sh

binary:
	dnsmasq/build-static.sh

check-binary:
	cd dist && sha256sum -c dnsmasq-blocker-*-mips-static.sha256
