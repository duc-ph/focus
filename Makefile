.PHONY: help venv install dev test lint uninstall clean

PY ?= python3
VENV := .venv
BIN := $(VENV)/bin

help:
	@echo "Targets:"
	@echo "  make dev        Create venv and install in editable mode with dev deps"
	@echo "  make test       Run the test suite"
	@echo "  make lint       Run ruff"
	@echo "  make install    Install the package and the launchd daemon (needs sudo)"
	@echo "  make uninstall  Remove the launchd daemon and unblock"
	@echo "  make clean      Remove build/venv artifacts"

$(VENV):
	$(PY) -m venv $(VENV)
	$(BIN)/pip install --upgrade pip

dev: $(VENV)
	$(BIN)/pip install -e ".[dev]"

test: dev
	$(BIN)/pytest

lint: dev
	$(BIN)/ruff check src tests

install:
	$(PY) -m pip install .
	sudo focus install

uninstall:
	sudo focus uninstall

clean:
	rm -rf $(VENV) build dist src/*.egg-info .pytest_cache .ruff_cache
	find . -name __pycache__ -type d -prune -exec rm -rf {} +
