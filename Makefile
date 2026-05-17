.PHONY: format lint deploy-pixel flutter-analyze flutter-run flutter-test

# --- Python (training notebooks + offline scripts) ---

lint:
	uv run ruff check notebooks/

format:
	uv run ruff check --select I --fix notebooks/
	uv run ruff format notebooks/

# --- Flutter ---

flutter-analyze:
	cd flutter && flutter analyze

flutter-test:
	cd flutter && flutter test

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
		cd flutter && flutter run "$${DEFINES[@]}" $(ARGS)'

deploy-pixel:
	bash scripts/deploy_pixel.sh
