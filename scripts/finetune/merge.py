"""Merge the lora_faces PEFT adapter into the base Gemma 4 E2B model.

The adapter targets both vision tower and language model layers. Edge
runtimes (MediaPipe / LiteRT-LM) only apply LoRA to language attention at
inference, so the vision-side training (pose/occlusion face-verification
robustness) must be baked into the base weights via offline merge.

Output is a standalone multimodal HF checkpoint ready for `ai-edge-torch`
conversion to a `.litertlm` bundle for on-device inference.

Usage:
    uv run --extra train python scripts/finetune/merge.py
"""

from pathlib import Path

import torch
from peft import PeftModel
from transformers import AutoModelForImageTextToText, AutoProcessor

REPO_ROOT = Path(__file__).resolve().parents[2]
ADAPTER_PATH = REPO_ROOT / "lora_faces"
OUTPUT_PATH = REPO_ROOT / "models" / "gemma4-e2b-faces"
BASE_MODEL = "unsloth/gemma-4-E2B-it"


def main() -> None:
    OUTPUT_PATH.mkdir(parents=True, exist_ok=True)

    base = AutoModelForImageTextToText.from_pretrained(
        BASE_MODEL,
        torch_dtype=torch.bfloat16,
        device_map="cpu",
    )
    merged = PeftModel.from_pretrained(base, ADAPTER_PATH).merge_and_unload()
    merged.save_pretrained(OUTPUT_PATH, safe_serialization=True)

    processor = AutoProcessor.from_pretrained(ADAPTER_PATH)
    processor.save_pretrained(OUTPUT_PATH)

    print(f"Merged model written to {OUTPUT_PATH}")


if __name__ == "__main__":
    main()
