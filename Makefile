.DEFAULT_GOAL := help

.PHONY: help install dev build typecheck test check all clean

help: ## List available targets
	@awk 'BEGIN {FS = ":.*?## "} /^[a-zA-Z_-]+:.*?## / {printf "%-12s %s\n", $$1, $$2}' $(MAKEFILE_LIST)

install: ## Install locked dependencies
	npm ci

dev: ## Run the Vite development server
	npm run dev

build: ## Type-check and build the static client into dist/
	npm run build

typecheck: ## Run the TypeScript compiler without emitting
	npm run typecheck

test: ## Run the Vitest suite
	npm test

check: typecheck test ## Run the static checks and tests

all: check build ## Run checks and produce the production build

clean: ## Remove generated build output
	rm -rf dist coverage
