"""Application settings loaded from environment variables."""

from pathlib import Path

from pydantic import computed_field
from pydantic_settings import BaseSettings, SettingsConfigDict

from backend.llm.models import Backend, ModelConfig, ModelName, get_model


class Settings(BaseSettings):
    model_config = SettingsConfigDict(env_file=".env", extra="ignore")

    # LLM — switch via env
    llm_config: ModelName = ModelName.GEMMA4_E2B
    llm_backend: Backend = Backend.OLLAMA

    # Embeddings
    embedding_model: str = "embeddinggemma"
    face_model: str = "buffalo_l"

    # API keys (only needed for remote backends)
    huggingface_api_key: str = ""
    google_api_key: str = ""

    # Langfuse observability (empty = tracing disabled)
    langfuse_public_key: str = ""
    langfuse_secret_key: str = ""
    langfuse_base_url: str = "https://us.cloud.langfuse.com"

    # Paths
    packs_dir: Path = Path("packs")
    data_dir: Path = Path("data")
    photos_dir: Path = Path("data/photos")
    thumbnails_dir: Path = Path("data/thumbnails")

    @computed_field
    @property
    def llm_model_config(self) -> ModelConfig:
        return get_model(self.llm_config)


settings = Settings()
