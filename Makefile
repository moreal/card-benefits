# Repository-wide developer commands. Each target maps to a CI job.
CABAL ?= cabal
NPM   ?= npm

.PHONY: all build test test-engine test-api test-web test-extractor lint format format-check ci

all: build

build:
	$(CABAL) build all

test: test-engine test-api test-web test-extractor

test-engine:
	$(CABAL) test card-engine --test-show-details=direct

test-api:
	$(CABAL) test card-api --test-show-details=direct

test-web:
	cd web && $(NPM) test

test-extractor:
	python3 -m unittest discover -s extractor/tests -t extractor

lint: format-check
	$(CABAL) build all --ghc-options=-Werror
	cd web && $(NPM) run lint

# Haskell formatting uses fourmolu (config: fourmolu.yaml). It is optional
# locally; CI runs it via haskell-actions/run-fourmolu.
format:
	@if command -v fourmolu >/dev/null 2>&1; then \
	  fourmolu --mode inplace $$(git ls-files '*.hs'); \
	else echo "fourmolu not installed; skipping Haskell formatting"; fi
	cd web && $(NPM) run format

format-check:
	@if command -v fourmolu >/dev/null 2>&1; then \
	  fourmolu --mode check $$(git ls-files '*.hs'); \
	else echo "fourmolu not installed; skipping Haskell format check"; fi

ci: lint test
