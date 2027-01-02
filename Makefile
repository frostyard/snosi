# The make gate (frostyard/core ADR-0043, ADR-0044, ADR-0071 row B4).
# Image builds stay in the Justfile (`just --list`); they need root and run in
# GitHub Actions. These targets are credential-free and need no root.
#
#   make verify  the baseline gate: the template gate (agent symlinks, docs
#                index, risk-path list, corrections, vendored core copies),
#                its Node tests, the repository policy tests, the ADR-0018
#                retirement guard, the forky tag promotion fixtures, the
#                snosi-stream and bootc finalize durability fixtures, the Snow
#                boot title test, the preset vendor pin test, and the Snow
#                branding tests. It runs
#                ShellCheck through scripts/shellcheck.sh, the same script
#                that validate.yml runs. It does not change the checkout.
#                test/cosign-format-test.py downloads the pinned Cosign, so it
#                needs the network and x86_64 Linux. The Snow desktop tests
#                need system packages listed in docs/design/testing.md.
#   make check   the developer gate; the same as verify.
#   make ci      verify, plus the corrections records check against BASE
#                when BASE is set (CI passes the pull request base commit).
#
# validate.yml also runs scripts/shellcheck.sh and still runs the fixture
# tests. docs/design/testing.md describes both.
NODE_MAJOR := $(shell node -p "process.versions.node.split('.')[0]" 2>/dev/null)

.PHONY: verify check ci changelog-check test-changelog

verify:
	@if ! command -v node >/dev/null 2>&1; then echo "FAIL: make verify requires Node.js 22 or later (mise install)"; exit 1; fi
	@if [ "$(NODE_MAJOR)" = "" ] || [ "$(NODE_MAJOR)" -lt 22 ]; then echo "FAIL: make verify requires Node.js 22 or later (found: $$(node --version 2>/dev/null || echo missing))"; exit 1; fi
	@if ! command -v python3 >/dev/null 2>&1; then echo "FAIL: make verify requires python3"; exit 1; fi
	node scripts/check-template.mjs
	./scripts/shellcheck.sh
	node --test test/*.test.mjs
	$(MAKE) --no-print-directory test-changelog
	python3 ./test/policy-as-code-test.py
	python3 ./test/risk-paths-test.py
	python3 ./test/pr-triage-dispatch-test.py
	python3 ./test/build-workflow-permissions-test.py
	python3 ./test/workflow-pins-test.py
	python3 ./test/forky-publish-workflow-test.py
	python3 ./test/cosign-format-test.py
	./test/bootc-secure-forky-promotion-test.sh
	./test/snosi-stream-test.sh
	python3 ./test/metered-updates-test.py
	./test/bootc-container-policy-test.sh
	./test/bootc-finalize-durable-guard-test.sh
	./test/package-history-test.sh
	./test/snow-boot-menu-name-test.sh
	python3 ./test/console-issue-test.py
	./test/update-notify-units-test.sh
	./test/os-release-links-test.sh
	./test/preset-vendor-pin-test.sh
	python3 ./test/snow-ssh-default-test.py
	python3 ./test/snow-scanner-preset-test.py
	python3 ./test/grd-state-test.py
	./test/modemmanager-preset-test.sh
	python3 ./test/snow-printer-drivers-test.py
	python3 ./test/docs-bootc-switch-test.py
	python3 ./test/docs-firn-install-test.py
	python3 ./test/snow-greeter-branding-test.py
	python3 ./test/snow-avatar-test.py
	python3 ./test/snow-feature-launchers-test.py
	python3 ./test/snow-app-folders-test.py
	python3 ./test/snow-desktop-defaults-test.py
	/usr/bin/python3 ./test/snow-flatpak-update-test.py
	/usr/bin/python3 ./test/mpris-proxy-greeter-test.py
	/usr/bin/python3 ./test/snow-gsconnect-test.py
	python3 ./test/debian-leftovers-test.py
	python3 ./test/retirement-plan-test.py
	python3 ./test/feature-catalog-test.py

changelog-check:
	@if [ -z "$(BASE)" ]; then echo "changelog-check requires BASE=<ref>"; exit 2; fi
	node scripts/changelog.mjs check --manifest .github/changelog.json --base "$(BASE)" --head HEAD --event local --strict

test-changelog:
	node --test scripts/test-changelog.mjs

check: verify

ci: verify
	@if [ -n "$(BASE)" ]; then node scripts/check-corrections.mjs --base "$(BASE)"; fi
