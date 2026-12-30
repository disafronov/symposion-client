GODOT ?= godot
GDLINT ?= gdlint
GDFORMAT ?= gdformat
PYTHON ?= python3

.PHONY: help contract-metadata contract-check import format format-check lint test build check-export check all clean

help: ## List available targets
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "%-14s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

contract-metadata: ## Generate wire metadata from the pinned contract
	$(PYTHON) scripts/generate_contract_metadata.py

contract-check: ## Verify pinned contract metadata, fixtures and profile consistency
	$(PYTHON) scripts/generate_contract_metadata.py --check
	$(PYTHON) tests/check_contract_metadata.py
	$(PYTHON) contract/scripts/validate_fixtures.py

import: ## Import the Godot project and refresh the class cache
	$(GODOT) --headless --path . --editor --import

format: ## Format GDScript with gdformat
	$(GDFORMAT) src tests

format-check: ## Check GDScript formatting without modifying files
	$(GDFORMAT) --check src tests

lint: ## Lint GDScript with gdlint
	$(GDLINT) src tests

test: import ## Run the Godot test runner
	$(GODOT) --headless --path . --script res://tests/run_tests.gd

build: import ## Export the Godot Web client into dist/
	mkdir -p dist
	rm -rf dist/*
	$(GODOT) --headless --path . --export-release "Web" dist/index.html
	cp web/symposion.js web/vendor/qrcode.js dist/

check-export: build ## Verify the exported Web payload
	$(PYTHON) tests/check_export.py

check: contract-check format-check lint test ## Run contract, formatting, lint and tests

all: check build check-export ## Run checks and produce the Web export

clean: ## Remove local build and import caches
	rm -rf dist builds .godot
