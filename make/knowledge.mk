.PHONY: knowledge knowledge-setup knowledge-check

knowledge-setup: ## Install the pinned Repowise and index this repository
	@python3 scripts/setup/repowise_tool.py setup

knowledge-check: ## Verify the Repowise pin, telemetry, index and MCP
	@python3 scripts/setup/repowise_tool.py check

knowledge: ## Refresh the knowledge indexes (agentctl catalog and Repowise)
	@scripts/agents/agentctl knowledge rebuild
	@python3 scripts/setup/repowise_tool.py refresh
