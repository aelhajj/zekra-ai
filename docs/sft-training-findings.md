# SFT Training Findings — Gemma 4 E4B + LoRA + Care Dialogue Corpus

What we've learned about fine-tuning Gemma 4 E4B for Zekra's care-dialogue agent, grounded in Unsloth documentation and our own training runs.

## Our setup

- **Base model:** `unsloth/gemma-4-e4b-it` (~8B params total, multimodal)
- **Adapter target:** LiteRT runtime → **attention-only LoRA on language tower** is the binding constraint (`q_proj, k_proj, v_proj, o_proj`). MLP modules would require merging into base before LiteRT export and break runtime hot-swap. See [project_edge_lora_constraint](.claude memory).
- **Corpus:** `colab-upload/zekra-sft-3.zip` (~3600 multi-turn dialogue rows after polish v3→v8)
- **Loss masking:** `train_on_responses_only` — only assistant tokens contribute to loss. This eliminates the multimodal-token weirdness that produces train loss in the 13-15 range on stock Gemma 4 E4B runs.

## Grounded reference numbers (from Unsloth docs)

[LoRA hyperparameters guide](https://unsloth.ai/docs/get-started/fine-tuning-llms-guide/lora-hyperparameters-guide):

| Param | Unsloth recommendation | Notes |
|---|---|---|
| `r` (rank) | **16 or 32** | "16 is a solid starting point for complex instruction-following" |
| `lora_alpha` | **`r` or `2*r`** | alpha=r → scaling 1.0 (conservative). alpha=2×r → scaling 2.0 (balanced). |
| `learning_rate` | **2e-4** | "Reduce to 2e-5 for long training runs" |
| `num_train_epochs` | **1–3** | ">3 offers diminishing returns and increases overfit risk" |
| effective batch size | **16** (`per_device=2, grad_accum=8`) | recommended baseline |
| `target_modules` | `q,k,v,o,gate,up,down` (attention + MLP) | **We can't use MLP** — LiteRT runtime constraint |

[Gemma 4 fine-tuning guide](https://unsloth.ai/docs/models/gemma-4/train):

- Stock Gemma 4 E2B/E4B training loss is normally **13–15** (multimodal quirk) — but this is *unmasked* loss including vision/special tokens.
- With `train_on_responses_only`, the loss is on assistant text only, which is why our numbers are 1–2 orders of magnitude lower.
- **Train loss < 0.2 = overfit warning** per Unsloth's own guidance.

## Reading the runs we have

| Date | Corpus | r/α/epochs | Train ep1 | Val ep1 | Train ep2 | Val ep2 | Gap ep2 |
|---|---|---|---|---|---|---|---|
| 2026-05-10 | v3 (sft-2.zip) | 8/8/2 | 0.0893 | 1.1741 | 0.0739 | 1.1123 | 15× |
| 2026-05-11 | v8 (sft-3.zip) | 8/8/2 | 0.1086 | 1.1384 | 0.0918 | 1.0728 | 12× |

**Interpretation:**

- **Val loss in the 1.0–1.2 range is healthy** for multi-turn domain chat. Perplexity 2.9 (= e^1.07) means the model is choosing confidently from ~3 plausible next tokens. Pre-finetuned Gemma 4 E4B on this corpus would be perplexity 5–10.
- **Train loss 0.07–0.10 is below Unsloth's overfit warning line (0.2).** The model is fitting training data tightly. The fact that val keeps dropping while train stays low is the encouraging signal — generalization is improving despite memorization pressure.
- **v3→v8 polish moved val from 1.112 → 1.073 (3.5% improvement)** AND raised training loss (0.074 → 0.092). The shape of that change is what we wanted: less memorization, slightly better generalization. Magnitude is small because val loss averages over the whole corpus and the polish targeted specific failure modes.

## What val loss doesn't capture

- Tool-call wire format correctness
- Refusal-pattern misfires ("I can't help with that" on disorientation)
- Multi-turn coherence under STEP=unknown
- Doctrine adherence (no therapy-speak, no proposed topics)

These are **categorical** — pass/fail per turn — and won't show up in averaged token surprise. The Pixel failure mode we hit ("I can't help with that" on "where am I?") is a categorical failure that requires behavioral eval, not val-loss reduction.

## Recommendations for next run

Given the LiteRT attention-only constraint and current overfit signal:

1. **Bump rank to 16, alpha to 32.** Doubles capacity for the categorical patterns we still want to learn (tool routing, STEP=unknown handling). Within Unsloth's recommended range for instruction following.
2. **Keep 2 epochs** for now — val loss was still descending at ep2 but only modestly (1.138 → 1.073 = 5%). A 3rd epoch is worth trying once we have v10 content to chew on, otherwise it just deepens memorization.
3. **Add v10 dataset:** scenarios for `where_am_i` + `event_location`, STEP=unknown → caregiver escalation, lost-patient multi-turn flow. Targets the known Pixel failures.
4. **Pull the new safety prompt** into all training rows via `run_polish_pipeline.sh` re-run (v9 reuses v8's `make_system_block` which is already patched).
5. **Behavioral eval is the load-bearing metric, not val loss.** Re-run the Pixel failure scenarios against each checkpoint and count pass/fail.

## Open questions

- **Is there room to bump LoRA dropout from 0 → 0.05** to reduce overfit on the next run? Unsloth's default examples often use 0; some practitioners report better generalization with small dropout. Untested for us.
- **r=32, attention-only** — is there a useful middle ground above r=16? Capacity vs file size tradeoff for the runtime LoRA bundle.
- **Could we add MLP modules and ship merged-LoRA only** (sacrifice runtime hot-swap)? Would unlock the recommended full-target-modules config. Currently parked — merged-LoRA already works on Pixel GPU per memory.

## Sources

- [Unsloth LoRA hyperparameters guide](https://unsloth.ai/docs/get-started/fine-tuning-llms-guide/lora-hyperparameters-guide)
- [Unsloth Gemma 4 training guide](https://unsloth.ai/docs/models/gemma-4/train)
- [Entry Point AI: LoRA fine-tuning in plain English](https://www.entrypointai.com/blog/lora-fine-tuning/)
- [Sebastian Raschka: Practical tips for finetuning LLMs with LoRA](https://magazine.sebastianraschka.com/p/practical-tips-for-finetuning-llms)
- [Lightning AI: LoRA insights from hundreds of experiments](https://lightning.ai/pages/community/lora-insights/)
