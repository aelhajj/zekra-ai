"""Export fine-tuned LoRA adapters to GGUF format for Ollama.

Loads the base model + LoRA adapter, merges weights, and exports
to GGUF quantized format. Optionally creates an Ollama Modelfile.

Usage:
    uv run python scripts/finetune/export.py dialogue
    uv run python scripts/finetune/export.py faces
    uv run python scripts/finetune/export.py dialogue --quant q8_0
"""

import argparse
from pathlib import Path

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------

ADAPTERS_DIR = Path("adapters")

ADAPTER_PATHS = {
    "dialogue": ADAPTERS_DIR / "care-dialogue" / "lora",
    "faces": ADAPTERS_DIR / "face-verify" / "lora",
}

# Base model used for both adapters (must match what was used in train.py)
BASE_MODEL = "google/gemma-4-E4b-it"

QUANT_METHODS = ["q4_k_m", "q5_k_m", "q8_0", "f16"]
DEFAULT_QUANT = "q4_k_m"


# ---------------------------------------------------------------------------
# Ollama Modelfile templates
# ---------------------------------------------------------------------------

DIALOGUE_MODELFILE = """\
FROM {gguf_path}

SYSTEM \"\"\"You are Zekra, a warm and patient memory care companion for someone with \
Alzheimer's disease. You help the patient recognize people and share cherished \
memories  - gently, like a trusted family member. Never test recognition, never \
highlight memory failure, never give medical advice. If asked the same question \
repeatedly, answer warmly each time as if it's the first time.\"\"\"

PARAMETER temperature 0.7
PARAMETER top_p 0.9
"""

FACES_MODELFILE = """\
FROM {gguf_path}

SYSTEM \"\"\"You are a face verification expert specializing in cross-age recognition. \
Given two photos, determine whether they show the same person at different ages. \
Consider that facial bone structure persists across ages while skin texture, \
weight, and hair change. Be careful with family members who share genetic features.\"\"\"

PARAMETER temperature 0.3
PARAMETER top_p 0.9
"""

MODELFILES = {"dialogue": DIALOGUE_MODELFILE, "faces": FACES_MODELFILE}


# ---------------------------------------------------------------------------
# Export
# ---------------------------------------------------------------------------


def export(adapter: str, quant: str) -> None:
    """Merge LoRA adapter into base model and export as GGUF."""
    from unsloth import FastLanguageModel

    lora_dir = ADAPTER_PATHS[adapter]
    if not lora_dir.exists():
        print(f"Adapter not found at {lora_dir}. Run train.py first.")
        return

    output_dir = lora_dir.parent / f"gguf-{quant}"
    output_dir.mkdir(parents=True, exist_ok=True)

    # Load base model + LoRA
    print(f"Loading base model + LoRA from {lora_dir}")
    model, tokenizer = FastLanguageModel.from_pretrained(
        model_name=str(lora_dir),
        max_seq_length=2048,
        load_in_4bit=False,
    )

    # Export GGUF
    print(f"Exporting GGUF ({quant}) → {output_dir}")
    model.save_pretrained_gguf(
        str(output_dir),
        tokenizer,
        quantization_method=quant,
    )

    # Write Ollama Modelfile
    gguf_files = list(output_dir.glob("*.gguf"))
    if gguf_files:
        gguf_path = gguf_files[0]
        modelfile_content = MODELFILES[adapter].format(gguf_path=gguf_path)
        modelfile_path = output_dir / "Modelfile"
        modelfile_path.write_text(modelfile_content)
        print(f"Wrote Ollama Modelfile → {modelfile_path}")
        print(f"\nTo load in Ollama:")
        print(f"  ollama create zekra-{adapter} -f {modelfile_path}")
    else:
        print("Warning: no .gguf file found after export")

    print("Done.")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(description="Export Zekra LoRA adapter to GGUF/Ollama")
    parser.add_argument("adapter", choices=list(ADAPTER_PATHS), help="Which adapter to export")
    parser.add_argument(
        "--quant",
        default=DEFAULT_QUANT,
        choices=QUANT_METHODS,
        help=f"Quantization method (default: {DEFAULT_QUANT})",
    )
    parser.add_argument(
        "--model", type=str, default=BASE_MODEL, help=f"Override base model (default: {BASE_MODEL})"
    )
    args = parser.parse_args()

    export(args.adapter, args.quant)


if __name__ == "__main__":
    main()
