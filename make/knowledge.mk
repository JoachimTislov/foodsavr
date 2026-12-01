.PHONY: knowledge knowledge-setup knowledge-check

# Repowise: local codebase index (graph, risk, decisions, health) read by the `knowledge` skill.
# Pinned here only; bump after a release is at least two weeks old. Indexing makes no LLM calls
# (--no-prose) and telemetry is off. AGPL-3.0, run as a standalone tool, never vendored.
REPOWISE_VERSION ?= 0.61.0

knowledge-setup: ## Install the pinned repowise and index this repository
	@uv tool install --force "repowise==$(REPOWISE_VERSION)"
	@DO_NOT_TRACK=1 repowise telemetry disable
	@DO_NOT_TRACK=1 repowise init --yes --no-prose

knowledge-check: ## Check the installed repowise matches the pin
	@repowise --version 2>/dev/null | grep -qF "$(REPOWISE_VERSION)" || { echo "repowise $(REPOWISE_VERSION) missing; run make knowledge-setup" >&2; exit 1; }

knowledge: ## Refresh the knowledge indexes (agentctl catalog and repowise)
	@scripts/agents/agentctl knowledge rebuild
	@if command -v repowise >/dev/null; then DO_NOT_TRACK=1 repowise update; else echo "repowise not installed; run make knowledge-setup"; fi
