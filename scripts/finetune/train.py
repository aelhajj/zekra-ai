"""Unified Unsloth LoRA training script for both Zekra adapters.

Adapter 1 (dialogue): Care dialogue LoRA  - text-only, ShareGPT format
Adapter 2 (faces):    Face verification LoRA  - multimodal VLM, ShareGPT + images

Usage:
    uv run python scripts/finetune/train.py dialogue
    uv run python scripts/finetune/train.py faces
    uv run python scripts/finetune/train.py dialogue --epochs 5 --lr 3e-4
"""

import argparse
import platform
from dataclasses import dataclass, field
from pathlib import Path

from datasets import load_dataset
from trl import SFTConfig, SFTTrainer

# Auto-detect backend: unsloth-mlx on Apple Silicon, unsloth on CUDA
_IS_APPLE_SILICON = platform.system() == "Darwin" and platform.machine() == "arm64"

if _IS_APPLE_SILICON:
    from unsloth_mlx import FastLanguageModel
    from unsloth_mlx.chat_templates import get_chat_template, standardize_sharegpt

    # unsloth-mlx doesn't have FastVisionModel yet — face adapter needs CUDA
    FastVisionModel = None
    print("Backend: unsloth-mlx (Apple Silicon / MLX)")
else:
    from unsloth import FastLanguageModel, FastVisionModel
    from unsloth.chat_templates import get_chat_template, standardize_sharegpt

    print("Backend: unsloth (CUDA)")

# ---------------------------------------------------------------------------
# Adapter configurations
# ---------------------------------------------------------------------------

PREPARED_DIR = Path("data/finetune/prepared")
OUTPUT_BASE = Path("adapters")


@dataclass
class AdapterConfig:
    name: str
    model_name: str
    train_file: Path
    val_file: Path
    output_dir: Path
    is_vision: bool = False

    # LoRA
    lora_r: int = 16
    lora_alpha: int = 16
    lora_dropout: float = 0.0
    target_modules: list[str] = field(
        default_factory=lambda: [
            "q_proj",
            "k_proj",
            "v_proj",
            "o_proj",
            "gate_proj",
            "up_proj",
            "down_proj",
        ]
    )

    # Training
    max_seq_length: int = 2048
    batch_size: int = 1
    gradient_accumulation_steps: int = 4
    epochs: int = 3
    max_steps: int = -1  # -1 = use epochs
    learning_rate: float = 2e-4
    warmup_steps: int = 10
    logging_steps: int = 10
    load_in_4bit: bool = True
    seed: int = 42


DIALOGUE_CONFIG = AdapterConfig(
    name="care-dialogue",
    model_name="google/gemma-4-E4b-it",
    train_file=PREPARED_DIR / "care_dialogue_train.jsonl",
    val_file=PREPARED_DIR / "care_dialogue_val.jsonl",
    output_dir=OUTPUT_BASE / "care-dialogue",
    is_vision=False,
    max_seq_length=2048,
    epochs=3,
)

FACES_CONFIG = AdapterConfig(
    name="face-verify",
    model_name="google/gemma-4-E4b-it",
    train_file=PREPARED_DIR / "face_verify_train.jsonl",
    val_file=PREPARED_DIR / "face_verify_val.jsonl",
    output_dir=OUTPUT_BASE / "face-verify",
    is_vision=True,
    max_seq_length=2048,
    epochs=3,
)

CONFIGS = {"dialogue": DIALOGUE_CONFIG, "faces": FACES_CONFIG}


# ---------------------------------------------------------------------------
# Training
# ---------------------------------------------------------------------------


def train(cfg: AdapterConfig) -> None:
    """Run LoRA fine-tuning with Unsloth."""
    cfg.output_dir.mkdir(parents=True, exist_ok=True)

    # --- Load model ---
    print(f"Loading model: {cfg.model_name} ({'VLM' if cfg.is_vision else 'text'})")
    if cfg.is_vision and FastVisionModel is None:
        print("ERROR: Face verification adapter requires FastVisionModel (CUDA only).")
        print("Run on a machine with an NVIDIA GPU or use Kaggle/Colab.")
        return
    if cfg.is_vision:
        model, tokenizer = FastVisionModel.from_pretrained(
            model_name=cfg.model_name,
            max_seq_length=cfg.max_seq_length,
            load_in_4bit=cfg.load_in_4bit,
            use_gradient_checkpointing="unsloth",
        )
        model = FastVisionModel.get_peft_model(
            model,
            r=cfg.lora_r,
            lora_alpha=cfg.lora_alpha,
            lora_dropout=cfg.lora_dropout,
            target_modules=cfg.target_modules,
            bias="none",
            use_gradient_checkpointing="unsloth",
            random_state=cfg.seed,
            max_seq_length=cfg.max_seq_length,
        )
    else:
        model, tokenizer = FastLanguageModel.from_pretrained(
            model_name=cfg.model_name,
            max_seq_length=cfg.max_seq_length,
            load_in_4bit=cfg.load_in_4bit,
        )
        model = FastLanguageModel.get_peft_model(
            model,
            r=cfg.lora_r,
            lora_alpha=cfg.lora_alpha,
            lora_dropout=cfg.lora_dropout,
            target_modules=cfg.target_modules,
            bias="none",
            use_gradient_checkpointing="unsloth",
            random_state=cfg.seed,
            max_seq_length=cfg.max_seq_length,
        )

    # --- Load data ---
    print(f"Loading data: {cfg.train_file}")
    train_ds = load_dataset("json", data_files=str(cfg.train_file), split="train")
    train_ds = standardize_sharegpt(train_ds)

    tokenizer = get_chat_template(
        tokenizer,
        chat_template="gemma",
        mapping={"role": "from", "content": "value", "user": "human", "assistant": "gpt"},
    )

    def format_conversations(examples: dict) -> dict:
        convos = examples["conversations"]
        texts = [
            tokenizer.apply_chat_template(c, tokenize=False, add_generation_prompt=False)
            for c in convos
        ]
        return {"text": texts}

    train_ds = train_ds.map(format_conversations, batched=True)

    # --- Train ---
    print(f"Training adapter: {cfg.name}")
    trainer = SFTTrainer(
        model=model,
        tokenizer=tokenizer,
        train_dataset=train_ds,
        args=SFTConfig(
            max_seq_length=cfg.max_seq_length,
            per_device_train_batch_size=cfg.batch_size,
            gradient_accumulation_steps=cfg.gradient_accumulation_steps,
            warmup_steps=cfg.warmup_steps,
            num_train_epochs=cfg.epochs,
            max_steps=cfg.max_steps,
            learning_rate=cfg.learning_rate,
            logging_steps=cfg.logging_steps,
            output_dir=str(cfg.output_dir),
            optim="adamw_8bit",
            seed=cfg.seed,
            dataset_num_proc=1,
        ),
    )

    stats = trainer.train()
    print(f"\nTraining complete: {stats.metrics}")

    # --- Save LoRA adapter ---
    adapter_dir = cfg.output_dir / "lora"
    model.save_pretrained(str(adapter_dir))
    tokenizer.save_pretrained(str(adapter_dir))
    print(f"Saved LoRA adapter → {adapter_dir}")


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main() -> None:
    parser = argparse.ArgumentParser(description="Zekra LoRA fine-tuning via Unsloth")
    parser.add_argument("adapter", choices=list(CONFIGS), help="Which adapter to train")
    parser.add_argument("--epochs", type=int, help="Override number of epochs")
    parser.add_argument("--lr", type=float, help="Override learning rate")
    parser.add_argument("--max-steps", type=int, help="Override max steps (-1 = use epochs)")
    parser.add_argument("--batch-size", type=int, help="Override batch size")
    parser.add_argument("--lora-r", type=int, help="Override LoRA rank")
    parser.add_argument("--model", type=str, help="Override model name")
    args = parser.parse_args()

    cfg = CONFIGS[args.adapter]

    # Apply overrides
    if args.epochs is not None:
        cfg.epochs = args.epochs
    if args.lr is not None:
        cfg.learning_rate = args.lr
    if args.max_steps is not None:
        cfg.max_steps = args.max_steps
    if args.batch_size is not None:
        cfg.batch_size = args.batch_size
    if args.lora_r is not None:
        cfg.lora_r = args.lora_r
    if args.model is not None:
        cfg.model_name = args.model

    print(f"Config: {cfg}")
    train(cfg)


if __name__ == "__main__":
    main()
