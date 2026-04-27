"""LLM model configuration registry.

One model name, backend chosen separately via LLM_BACKEND env var.

To switch in .env:
  LLM_CONFIG=gemma4-e2b
  LLM_BACKEND=ollama       (local, for demo/production)
  LLM_BACKEND=huggingface  (remote, for dev when GPU is busy)
"""

from dataclasses import dataclass
from enum import StrEnum


class Backend(StrEnum):
    OLLAMA = "ollama"
    HF = "huggingface"
    GENAI = "genai"


@dataclass(frozen=True)
class ModelConfig:
    """A backend-agnostic model definition."""

    ollama_tag: str
    hf_repo: str
    genai_model: str | None = None  # Google GenAI model name
    supports_vision: bool = False
    provider: str | None = None  # HF inference provider
    max_tokens: int = 4096


GEMMA4_E2B = ModelConfig(
    ollama_tag="gemma4:e2b",
    hf_repo="google/gemma-4-E2B-it",
    supports_vision=True,
)

GEMMA4_E4B = ModelConfig(
    ollama_tag="gemma4:e4b",
    hf_repo="google/gemma-4-E4B-it",
    supports_vision=True,
)


GEMMA4_31B = ModelConfig(
    ollama_tag="gemma4:31b",
    hf_repo="google/gemma-4-31B-it",
    supports_vision=True,
    provider="novita",
)

GEMINI_FLASH = ModelConfig(
    ollama_tag="",
    hf_repo="",
    genai_model="gemini-2.5-flash",
)

GEMINI_PRO = ModelConfig(
    ollama_tag="",
    hf_repo="",
    genai_model="gemini-2.5-pro",
)

GEMINI_FLASH_LITE = ModelConfig(
    ollama_tag="",
    hf_repo="",
    genai_model="gemini-2.5-flash-lite",
)

QWEN35_27B = ModelConfig(
    ollama_tag="qwen3.5:27b",
    hf_repo="Qwen/Qwen3.5-27B",
    supports_vision=True,
    provider="featherless-ai",
)


LLAMA4_SCOUT = ModelConfig(
    ollama_tag="llama4-scout:17b",
    hf_repo="meta-llama/Llama-4-Scout-17B-16E-Instruct",
    supports_vision=True,
    provider="groq",
)


class ModelName(StrEnum):
    GEMMA4_E2B = "gemma4-e2b"
    GEMMA4_E4B = "gemma4-e4b"
    GEMMA4_31B = "gemma4-27b"
    GEMINI_FLASH = "gemini-flash"
    GEMINI_PRO = "gemini-pro"
    GEMINI_FLASH_LITE = "gemini-flash-lite"
    QWEN35_27B = "qwen3.5-27b"
    LLAMA4_SCOUT = "llama4-scout"


CONFIGS: dict[ModelName, ModelConfig] = {
    ModelName.GEMMA4_E2B: GEMMA4_E2B,
    ModelName.GEMMA4_E4B: GEMMA4_E4B,
    ModelName.GEMMA4_31B: GEMMA4_31B,
    ModelName.GEMINI_FLASH: GEMINI_FLASH,
    ModelName.GEMINI_PRO: GEMINI_PRO,
    ModelName.GEMINI_FLASH_LITE: GEMINI_FLASH_LITE,
    ModelName.QWEN35_27B: QWEN35_27B,
    ModelName.LLAMA4_SCOUT: LLAMA4_SCOUT,
}


def get_model(name: ModelName) -> ModelConfig:
    return CONFIGS[name]
