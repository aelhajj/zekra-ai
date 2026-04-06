"""FastAPI application factory."""

from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware

from backend.api.routes import router


def create_app() -> FastAPI:
    app = FastAPI(
        title="Zekra — Alzheimer's Memory Care",
        description="Knowledge Graph of people through time with Gemma 4 multimodal",
        version="0.1.0",
    )

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_methods=["*"],
        allow_headers=["*"],
    )

    app.include_router(router)

    return app


app = create_app()
