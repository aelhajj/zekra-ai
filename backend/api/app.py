"""FastAPI application factory."""

from collections.abc import AsyncIterator
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse
from fastapi.staticfiles import StaticFiles

from backend.api.dependencies import get_langfuse_handler
from backend.api.errors import register_error_handlers
from backend.api.v1 import router as v1_router
from backend.config import settings
from backend.logging import logger


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
    """Graceful shutdown — flush Langfuse so pending spans survive uvicorn exit."""
    yield
    if get_langfuse_handler() is not None:
        from langfuse import get_client

        logger.info("Flushing Langfuse spans before shutdown")
        get_client().flush()


def create_app() -> FastAPI:
    app = FastAPI(
        title="Zekra — Alzheimer's Memory Care",
        description="Knowledge Graph of people through time with Gemma 4 multimodal",
        version="0.1.0",
        lifespan=lifespan,
    )

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_methods=["*"],
        allow_headers=["*"],
    )

    # --- Error handling ---

    register_error_handlers(app)

    @app.exception_handler(Exception)
    async def unhandled_exception_handler(request: Request, exc: Exception) -> JSONResponse:
        logger.error("Unhandled error on %s %s: %s", request.method, request.url.path, exc)
        return JSONResponse(
            status_code=500,
            content={"detail": "Internal server error"},
        )

    # --- Health (unversioned) ---

    @app.get("/health")
    def health() -> dict:
        return {"status": "ok"}

    # --- v1 routes ---

    app.include_router(v1_router)

    # --- Static files (face thumbnails) ---

    app.mount("/thumbnails", StaticFiles(directory=settings.thumbnails_dir), name="thumbnails")
    app.mount("/photos", StaticFiles(directory=settings.photos_dir), name="photos")

    return app


app = create_app()
