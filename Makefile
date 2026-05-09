.PHONY: run dev setup-kg setup-db reset-db lint format typecheck test install-runtime typecheck-runtime dev-frontend build-frontend deploy-pixel flutter-analyze flutter-run

# --- Python backend (hub mode) ---

run:
	PYTHONPATH=. uv run uvicorn backend.api.app:app --reload

setup-kg:
	PYTHONPATH=. uv run python scripts/setup_kg.py

setup-db:
	@mkdir -p packs data/photos data/thumbnails
	@echo "Ensuring Kuzu schema + SQLite tables..."
	@PYTHONPATH=. uv run python -c "\
	import kuzu; \
	from backend.config import settings; \
	from backend.graph.schema import init_schema; \
	db = kuzu.Database(str(settings.packs_dir / 'zekra.kuzu')); \
	init_schema(kuzu.Connection(db)); \
	from backend.llm.checkpointer import get_checkpointer; \
	get_checkpointer(); \
	print('Databases ready.')"

reset-db:
	@echo "Removing Kuzu DB, SQLite checkpoints, thumbnails, and ingest photos..."
	rm -rf packs/zekra.kuzu packs/checkpoints.sqlite data/thumbnails data/photos/ingest
	@mkdir -p packs data/photos data/thumbnails
	@echo "Databases reset. Run 'make setup-db' or 'make dev' to recreate."

lint:
	uv run ruff check backend/ scripts/ notebooks/

format:
	uv run ruff check --select I --fix backend/ scripts/ notebooks/
	uv run ruff format backend/ scripts/ notebooks/

test:
	uv run pytest tests/ -v

typecheck:
	uv run ty check backend/

# --- TypeScript runtime (offline mode) ---

install-runtime:
	cd runtime && npm install

typecheck-runtime:
	cd runtime && npx tsc --noEmit

# --- Flutter ---

deploy-pixel:
	bash scripts/deploy_pixel.sh

flutter-analyze:
	cd flutter && flutter analyze

# Run the Flutter app on the connected device with build-time secrets sourced
# from .env. Pass extra flutter-run args via ARGS, e.g.
#   make flutter-run ARGS="-d emulator-5554 --debug"
flutter-run:
	@bash -c '\
		set -a; \
		[ -f .env ] && source .env; \
		set +a; \
		DEFINES=(); \
		[ -n "$$MAPBOX_PUBLIC_TOKEN" ] && DEFINES+=("--dart-define=MAPBOX_PUBLIC_TOKEN=$$MAPBOX_PUBLIC_TOKEN"); \
		[ -n "$$ZEKRA_LLM" ] && DEFINES+=("--dart-define=ZEKRA_LLM=$$ZEKRA_LLM"); \
		[ -n "$$HF_TOKEN" ] && DEFINES+=("--dart-define=HF_TOKEN=$$HF_TOKEN"); \
		[ -n "$$ZEKRA_HF_MODEL" ] && DEFINES+=("--dart-define=ZEKRA_HF_MODEL=$$ZEKRA_HF_MODEL"); \
		[ -n "$$ZEKRA_HF_PROVIDER" ] && DEFINES+=("--dart-define=ZEKRA_HF_PROVIDER=$$ZEKRA_HF_PROVIDER"); \
		cd flutter && flutter run "$${DEFINES[@]}" $(ARGS)'

# --- Frontend ---

dev-frontend:
	cd frontend && npm run dev

build-frontend:
	cd frontend && npm run build

# --- All ---

dev: setup-db
	@echo "Starting Ollama, backend, and frontend..."
	@ollama serve &>/dev/null & echo "Ollama PID: $$!"
	@sleep 2
	@PYTHONPATH=. uv run uvicorn backend.api.app:app --reload & echo "Backend PID: $$!"
	@cd frontend && npm run dev

install: install-runtime
	cd frontend && npm install
	uv sync

check: typecheck typecheck-runtime lint
