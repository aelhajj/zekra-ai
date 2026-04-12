.PHONY: run dev setup-kg lint format typecheck install-runtime typecheck-runtime dev-frontend build-frontend

# --- Python backend (hub mode) ---

run:
	PYTHONPATH=. uv run uvicorn backend.api.app:app --reload

setup-kg:
	PYTHONPATH=. uv run python scripts/setup_kg.py

lint:
	uv run ruff check backend/ scripts/

format:
	uv run ruff check --select I --fix backend/ scripts/
	uv run ruff format backend/ scripts/

typecheck:
	uv run ty check backend/

# --- TypeScript runtime (offline mode) ---

install-runtime:
	cd runtime && npm install

typecheck-runtime:
	cd runtime && npx tsc --noEmit

# --- Frontend ---

dev-frontend:
	cd frontend && npm run dev

build-frontend:
	cd frontend && npm run build

# --- All ---

dev:
	@echo "Starting Ollama, backend, and frontend..."
	@ollama serve &>/dev/null & echo "Ollama PID: $$!"
	@sleep 2
	@PYTHONPATH=. uv run uvicorn backend.api.app:app --reload & echo "Backend PID: $$!"
	@cd frontend && npm run dev

install: install-runtime
	cd frontend && npm install
	uv sync

check: typecheck typecheck-runtime lint
