# Convenience targets for the build host. Nothing here runs on the router.
SCRIPTS := localdns/blocker/*.sh localdns/install/*.sh localdns/bin/*.sh build/dnsmasq/build-static.sh build/unbound/build-static.sh build/*.sh \
           bench/*.sh tests/*.sh République-ER6P-configuration/tools/*.sh

.PHONY: help lint test test-unbound binary unbound check-binary reproduce
help:
	@echo "make lint          bash -n and shellcheck on every script"
	@echo "make test          updater and sanitizer test suites (DNSMASQ_TEST_BIN=/usr/sbin/dnsmasq adds the apply tests)"
	@echo "make test-unbound  (root) the kit's static MIPS Unbound under qemu with the generated config and unit"
	@echo "make binary        cross-build localdns/dist/dnsmasq-<version>-mips-static from the pinned upstream commit"
	@echo "make unbound       cross-build localdns/dist/unbound-<version>-mips-static.tar.gz from pinned release tarballs"
	@echo "make check-binary  verify the files in localdns/dist/ against their .sha256 files"
	@echo "make reproduce     rebuild both, then fail if any tracked checksum in localdns/dist/ changed"

lint:
	for f in $(SCRIPTS); do bash -n "$$f" || exit 1; done
	shellcheck -S warning -x $(SCRIPTS)

test:
	tests/test-updater.sh
	République-ER6P-configuration/tools/test-sanitize.sh

test-unbound:
	tests/test-unbound-qemu.sh

binary:
	build/dnsmasq/build-static.sh

unbound:
	build/unbound/build-static.sh

check-binary:
	cd localdns/dist && sha256sum -c dnsmasq-*.sha256 unbound-*.sha256

# The builds rewrite the .sha256 files, so the meaningful test is that git sees no change in them.
reproduce: binary unbound
	@git status --porcelain -- localdns/dist | grep . && { echo "NOT REPRODUCED: the build changed or added files above"; exit 1; } || echo "reproduced: localdns/dist/*.sha256 unchanged"
