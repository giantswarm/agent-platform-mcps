# Custom targets, auto-included by the root Makefile's `include Makefile.*.mk`.
# Lives outside the devctl-generated Makefile.gen.app.mk so it survives
# regeneration. DO NOT move these targets into the generated file.

##@ Custom

CHART_DIR ?= helm/agent-platform-mcps
GOLDEN_DIR ?= tests/golden
GUARDS_DIR ?= tests/guards
HELM ?= helm
# CI pins Helm v3 (the golden files are v3 output; v4 renders a blank line
# before each `---`), so the render check refuses any other major with a reason.
HELM_MAJOR ?= 3
# Render output and the downloaded CRDs and kubectl-validate stay in the
# repository's git-ignored .render/, never in a shared /tmp.
RENDER_OUT ?= $(CURDIR)/.render
# ABS versions a branch build `<semver>-dev.<branch>.<YYYY-MM-DD>.<HH-MM-SS>.<sha>`
# and `helm.sh/chart` is `<name>-<version>` cut to 63 characters. When the cut
# lands on a "." the label value is invalid and the API server rejects every
# labelled object (giantswarm/model-manager#59 hit it with a 16-character
# branch). For this chart's name a 12-character branch puts the "." exactly at
# position 63, so this version exercises the helper's trailing-character trim.
LABEL_GUARD_VERSION ?= 0.9.0-dev.chart-labels.2026-09-07.17-06-51.1772009
# The agentgateway CRDs the rendered agentgateway.dev objects are validated
# against: the giantswarm/agentgateway chart release the fleet runs (its crds/
# directory carries the CRD patches the packaged chart applies, so it is the
# schema the API server holds, not upstream's). Bump with the fleet.
AGENTGATEWAY_CRDS_VERSION ?= v2.1.2
AGENTGATEWAY_CRDS_URL ?= https://raw.githubusercontent.com/giantswarm/agentgateway/$(AGENTGATEWAY_CRDS_VERSION)/helm/agentgateway/crds
AGENTGATEWAY_CRDS ?= agentgateway.dev_agentgatewaybackends.yaml agentgateway.dev_agentgatewaypolicies.yaml
# kubectl-validate (kubernetes-sigs) validates a manifest against a CRD's
# structural schema the way the API server does, unknown fields refused --
# what server-side apply on kind does at install time and what a pruning API
# server hides. Taken from PATH when present, otherwise downloaded once.
KUBECTL_VALIDATE_VERSION ?= v0.0.4
KUBECTL_VALIDATE ?= $(shell command -v kubectl-validate 2>/dev/null || echo $(RENDER_OUT)/bin/kubectl-validate)

# The chart renders CRs only, so its contract is the rendered YAML: every
# tests/golden/<case>/values.yaml and its optional values-overlay.yaml render
# byte for byte into expected.yaml
# (the release name and namespace match the fleet's HelmRelease). The guard
# cases under tests/guards/ must FAIL the render with the message on their
# first line (`# expect: <substring>`); the schema is skipped there so the
# template-time guard itself is what gets exercised. The label guard packages
# the chart with LABEL_GUARD_VERSION (as ABS does on a branch) and asserts every
# rendered `helm.sh/chart` value is a valid label value. The CRD guard validates
# every agentgateway.dev object of every golden render against the agentgateway
# CRDs at AGENTGATEWAY_CRDS_VERSION with unknown fields refused: a field the
# CRD does not declare fails here instead of being pruned by one API server and
# refused by another at install time.
.PHONY: verify-render
verify-render: ## Diff every tests/golden case against its expected.yaml, assert the tests/guards cases fail with their expected message, assert helm.sh/chart stays a valid label value for a branch-build version, and validate the rendered agentgateway.dev objects against the agentgateway CRDs.
	@echo "====> $@ ($(CHART_DIR))"
	@v=$$($(HELM) version --template '{{.Version}}' 2>/dev/null); \
		case "$$v" in v$(HELM_MAJOR).*) ;; *) echo "needs Helm v$(HELM_MAJOR) (found '$$v' from '$(HELM)'); the golden files are Helm v$(HELM_MAJOR) output, CI pins v3.17.3. Run with HELM=<path to a v$(HELM_MAJOR) binary>."; exit 1;; esac
	@$(HELM) dependency build "$(CHART_DIR)" --skip-refresh
	@set -e; set -- "$(CHART_DIR)"/charts/helm-mcp-lib-*.tgz; test "$$#" -eq 1; \
		tar -xOzf "$$1" helm-mcp-lib/schemas/musterMCPServer.schema.json | \
		cmp "$(CHART_DIR)/schemas/library/musterMCPServer.schema.json" -
	@mkdir -p $(RENDER_OUT)
	@set -e; for d in $(GOLDEN_DIR)/*/; do \
		c=$$(basename $$d); \
		set -- -f "$$d/values.yaml"; \
		if [ -f "$$d/values-overlay.yaml" ]; then set -- "$$@" -f "$$d/values-overlay.yaml"; fi; \
		$(HELM) template agent-platform-mcps $(CHART_DIR) -n agent-platform "$$@" > $(RENDER_OUT)/$$c.yaml; \
		if ! diff -u $$d/expected.yaml $(RENDER_OUT)/$$c.yaml; then \
			echo "FAIL: golden case $$c renders differently from $$d/expected.yaml (run 'make update-golden' if the change is intended)"; exit 1; \
		fi; \
		echo "ok: golden $$c"; \
	done
	@set -e; for f in $(GUARDS_DIR)/*.values.yaml; do \
		c=$$(basename $$f .values.yaml); \
		want=$$(sed -n '1s/^# expect: //p' $$f); \
		[ -n "$$want" ] || { echo "FAIL: $$f has no '# expect: <substring>' first line"; exit 1; }; \
		if $(HELM) template agent-platform-mcps $(CHART_DIR) -n agent-platform --skip-schema-validation -f $$f > $(RENDER_OUT)/guard-$$c.out 2>&1; then \
			echo "FAIL: guard case $$c rendered instead of failing"; cat $(RENDER_OUT)/guard-$$c.out; exit 1; \
		fi; \
		if ! grep -qF -- "$$want" $(RENDER_OUT)/guard-$$c.out; then \
			echo "FAIL: guard case $$c failed for the wrong reason (want '$$want'):"; cat $(RENDER_OUT)/guard-$$c.out; exit 1; \
		fi; \
		echo "ok: guard $$c"; \
	done
	@set -e; rm -rf $(RENDER_OUT)/label-guard; mkdir -p $(RENDER_OUT)/label-guard; \
		$(HELM) package $(CHART_DIR) --version $(LABEL_GUARD_VERSION) -d $(RENDER_OUT)/label-guard >/dev/null; \
		$(HELM) template agent-platform-mcps $(RENDER_OUT)/label-guard/agent-platform-mcps-$(LABEL_GUARD_VERSION).tgz -n agent-platform -f $(GOLDEN_DIR)/tool-group/values.yaml > $(RENDER_OUT)/label-guard/render.yaml; \
		labels=$$(sed -nE 's/^[[:space:]]*helm\.sh\/chart:[[:space:]]*"?([^"]*)"?[[:space:]]*$$/\1/p' $(RENDER_OUT)/label-guard/render.yaml | sort -u); \
		[ -n "$$labels" ] || { echo "FAIL: label guard rendered no helm.sh/chart label"; exit 1; }; \
		for l in $$labels; do \
			if ! echo "$$l" | grep -Eq '^[A-Za-z0-9]([-A-Za-z0-9_.]{0,61}[A-Za-z0-9])?$$'; then \
				echo "FAIL: helm.sh/chart value '$$l' is not a valid label value (chart version $(LABEL_GUARD_VERSION))"; exit 1; \
			fi; \
		done; \
		echo "ok: guard helm.sh/chart label ($$labels)"
	@set -e; mkdir -p $(RENDER_OUT)/crds $(RENDER_OUT)/bin; \
		for f in $(AGENTGATEWAY_CRDS); do \
			[ -s $(RENDER_OUT)/crds/$(AGENTGATEWAY_CRDS_VERSION)-$$f ] || curl -fsSL -o $(RENDER_OUT)/crds/$(AGENTGATEWAY_CRDS_VERSION)-$$f $(AGENTGATEWAY_CRDS_URL)/$$f; \
		done; \
		if [ ! -x "$(KUBECTL_VALIDATE)" ]; then \
			os=$$(uname -s | tr '[:upper:]' '[:lower:]'); arch=$$(uname -m | sed -e 's/x86_64/amd64/' -e 's/aarch64/arm64/'); \
			curl -fsSL https://github.com/kubernetes-sigs/kubectl-validate/releases/download/$(KUBECTL_VALIDATE_VERSION)/kubectl-validate_$${os}_$${arch}.tar.gz | tar xz -C $(RENDER_OUT)/bin kubectl-validate; \
		fi; \
		for d in $(GOLDEN_DIR)/*/; do \
			c=$$(basename $$d); \
			awk -v RS='\n---\n' '/apiVersion: agentgateway\.dev\//{sub(/^---\n/,""); printf "---\n%s\n", $$0}' $(RENDER_OUT)/$$c.yaml > $(RENDER_OUT)/$$c.agentgateway.yaml; \
			n=$$(grep -c '^kind:' $(RENDER_OUT)/$$c.agentgateway.yaml || true); \
			[ "$$n" -gt 0 ] || { echo "ok: guard agentgateway CRDs $$c (no agentgateway.dev objects)"; continue; }; \
			if ! $(KUBECTL_VALIDATE) --local-crds $(RENDER_OUT)/crds $(RENDER_OUT)/$$c.agentgateway.yaml; then \
				echo "FAIL: golden case $$c renders an agentgateway.dev object the agentgateway $(AGENTGATEWAY_CRDS_VERSION) CRDs do not accept"; exit 1; \
			fi; \
			echo "ok: guard agentgateway CRDs $$c ($$n objects)"; \
		done

.PHONY: update-golden
update-golden: ## Re-render every tests/golden/<case>/expected.yaml from its values.yaml. Review the diff before committing.
	@echo "====> $@ ($(CHART_DIR))"
	@$(HELM) dependency build "$(CHART_DIR)" --skip-refresh
	@set -e; for d in $(GOLDEN_DIR)/*/; do \
		set -- -f "$$d/values.yaml"; \
		if [ -f "$$d/values-overlay.yaml" ]; then set -- "$$@" -f "$$d/values-overlay.yaml"; fi; \
		$(HELM) template agent-platform-mcps $(CHART_DIR) -n agent-platform "$$@" > $$d/expected.yaml; \
		echo "wrote $$d/expected.yaml"; \
	done
