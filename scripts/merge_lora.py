"""Merge the face-verification LoRA adapter into the Gemma 4 E2B base model.

Produces a standalone model at `models/gemma-4-e2b-merged/` with vision-tower
adapter weights baked in — required before LiteRT conversion (LiteRT only
supports runtime LoRA on language attention layers).

Usage:
    python scripts/merge_lora.py

Runs on CPU (Mac-friendly). Needs ~10GB RAM for the merge.
"""

from pathlib import Path

import torch
from peft import PeftModel
from transformers import AutoModelForCausalLM, AutoProcessor

BASE_MODEL = "unsloth/gemma-4-E2B-it"
ADAPTER_PATH = Path("lora_faces")
OUTPUT_PATH = Path("models/gemma-4-e2b-merged")


def main() -> None:
    print(f"Loading base model: {BASE_MODEL}")
    model = AutoModelForCausalLM.from_pretrained(
        BASE_MODEL,
        torch_dtype=torch.float16,
        device_map="cpu",
    )

    print(f"Loading LoRA adapter: {ADAPTER_PATH}")
    model = PeftModel.from_pretrained(model, str(ADAPTER_PATH))

    print("Merging weights...")
    model = model.merge_and_unload()

    print(f"Saving merged model to: {OUTPUT_PATH}")
    OUTPUT_PATH.mkdir(parents=True, exist_ok=True)
    model.save_pretrained(OUTPUT_PATH)

    # Save processor (tokenizer + image processor) alongside the model
    print("Saving processor...")
    processor = AutoProcessor.from_pretrained(BASE_MODEL)
    processor.save_pretrained(OUTPUT_PATH)

    print("Done.")


if __name__ == "__main__":
    main()
