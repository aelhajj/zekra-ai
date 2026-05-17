# Gemma 4 tool-calling contract: canonical SDK path vs custom wire format

**Status:** decision pending. **Authored:** 2026-05-15 evening. **Author:** Claude pairing with Amanie. **Triggered by:** A/B/C/D probe sweep on base Gemma 4 E2B before any SFT is trained.

This doc exists so the next time someone (the user, future-me, a teammate) asks "are we sure we shouldn't pass tools?", we don't re-run the same experiment.

## TL;DR

Two contracts are in tension:

1. **Custom wire-format contract (current).** Runtime: `tools: const []`, `supportsFunctionCalls: false`. System prompt embeds a textual `<|tool_call>...<tool_call|>` wire-format example. Future SFT corpus would bake the envelope as raw string into assistant messages. Manual parser in [chat_flow.dart](../flutter/lib/agent/chat_flow.dart) extracts calls from raw text.
2. **Canonical SDK-native contract.** Runtime: `tools: <real schemas>`, `supportsFunctionCalls: true`. System prompt has prose only — no wire-format example. SFT corpus uses structured `assistant.tool_calls: [{type:"function", function:{name, arguments}}]` rows; tokenizer's `apply_chat_template(messages, tools=TOOLS, ...)` renders the `<|tool>declaration:...<tool|>` tokens at training time, matching the runtime minja render. SDK emits `FunctionCallResponse` directly; manual parser deletes.

**Recommendation: migrate to canonical SDK-native BEFORE the first SFT run.** Reasons below.

## What the empirical tests said today (2026-05-15)

5 fixed probes against Priya (seeded with 13 people, 2 meds, 2 reminders, 2 events), base Gemma 4 E2B-IT, no SFT, no fine-tune:

| Config | Prompt | `tools:` | `supportsFC` | Custom parser | Fires (of 15 turns) | Notes |
|---|---|---:|---:|---|---:|---|
| A | names only (V_A_baseline) | `[]` | false | on | 0 | E_today: disclaimer leak |
| B | per-tool descriptions (V_B) | `[]` | false | on | **1** (`whos_with_me`) | ⭐ E_today reads Arjun + Dr. Rao + Tamsulosin |
| B + tools-on | same B prompt | schemas | true | on | 0 | E_today regressed to disclaimer |
| SDK-native | prose-only, no wire-fmt example | schemas | true | on | 0 | E_today fabrication ("I can check today's summary") |
| Canonical-pure | prose-only, no wire-fmt example | schemas | true | **off** | 0 (killed @ 2 turns) | ❌ O_repeat regressed: "I do not have access to the current time" — `apply_chat_template(tools=...)` render crowds the system-prompt `Now:` channel |

Conclusion FROM THE DATA ALONE: variant B with `tools: const []` wins on the **current** (un-trained) model.

## Why that conclusion is misleading on its own

Both "tools-on" tests failed because the **base model has zero training signal** for when to fire any tool — it was never SFT'd. The differential between configs is dominated by what the system prompt does to the model's *general* understanding, not by the tool-calling apparatus.

Specifically:
- Variant B's per-tool descriptions act as a few-shot semantic hint ("`check_meds` — read med schedule status" hooks "did I take my pills" into the right semantic neighborhood).
- The wire-format example in the prompt is irrelevant to the base model — it has no training on what to emit; it's just narrative noise.
- Passing schemas via `tools:` makes flutter_gemma's minja render `<|tool>declaration:...<tool|>` blocks into the prompt. Base model sees OOD tokens, gets less aligned, fires nothing AND degrades graph reads.

So tools-on tested in this configuration is **expected to lose** — not because canonical is bad, but because the model wasn't trained on the rendered template.

## What Google / Unsloth / FunctionGemma docs say

From the user (sources unified):

> "Use the standard chat messages for Gemma 4 fine-tuning. Tool calls go in the `assistant` role as a structured `tool_calls` array (OpenAI-style: `{"type":"function","function":{"name":..., "arguments":...}}`). Tool results go in a separate `tool`-role message. You then let `apply_chat_template(messages, tools=TOOLS, add_generation_prompt=True)` render the actual `<|tool_call>...<tool_call|>` tokens — you never write them as literal text."

Google's FunctionGemma fine-tuning recipe:
```python
def create_conversation(sample):
    return {
        "messages": [
            {"role": "developer", "content": DEFAULT_SYSTEM_MSG},
            {"role": "user", "content": sample["user_content"]},
            {"role": "assistant",
             "tool_calls": [{"type": "function",
                             "function": {"name": sample["tool_name"],
                                          "arguments": json.loads(sample["tool_arguments"])}}]}
        ],
        "tools": TOOLS,
    }
# then: tokenizer.apply_chat_template(messages, tools=TOOLS,
#                                     add_generation_prompt=True, ...)
```

Universal rule across all sources: **keep the same chat template for training and inference.**

## Why our current corpus partially violates that rule (clarified after reading the notebook)

Half-canonical, half-not. Verified by reading [notebooks/care_dialogue_finetune_v6_a32_bal.ipynb](../notebooks/care_dialogue_finetune_v6_a32_bal.ipynb):

```python
texts = [
    tokenizer.apply_chat_template(
        convo, tools=LEAN_TOOLS, tokenize=False, add_generation_prompt=False
    ).removeprefix("<bos>")
    for convo in convos
]
```

The training **system side** is canonical — `apply_chat_template(tools=LEAN_TOOLS)` renders `<|tool>declaration:...<tool|>` blocks into the prompt at training time, exactly the form `flutter_gemma`'s minja produces at runtime when `tools: <schemas>` is passed.

But the training **assistant side** is non-canonical — the corpus rows (data/sft_v2/sft.final.jsonl, 3600 of them) have `<|tool_call>call:NAME{...}<tool_call|>` envelope strings baked as raw text inside the assistant message's `content`, instead of being represented as structured `tool_calls: [{type:"function", function:{name, arguments}}]` arrays. The tokenizer doesn't know those raw substrings are tool calls — they pass through as ordinary text tokens.

So we have three modes to consider:

| | System tokens | Assistant emission expected |
|---|---|---|
| **Training (as-built)** | canonical (`tools=LEAN_TOOLS` rendered) | raw `<|tool_call>` string |
| **Inference, `tools: []`** | none | raw `<|tool_call>` string (handled by manual parser) |
| **Inference, `tools: <schemas>`** | canonical (minja rendered, matches training) | `FunctionCallResponse` via SDK |

Tools-empty at inference matches **emission side only**. Tools-on matches **system side only**. **Neither matches both.** Today's tests show tools-empty wins, which is consistent with the model leaning harder on its trained emission form than on the system-prompt token shape.

The fully canonical fix is to rewrite the assistant side too — corpus rows become `assistant.tool_calls: [...]` arrays, the tokenizer renders both sides, and runtime + training match end-to-end.

This works fine for the model we'll fine-tune on this corpus. But:
- The model that goes through `apply_chat_template(tools=...)` at inference time sees DIFFERENT tokens than the ones we trained on (the tokenizer emits real `<|tool>declaration:...<tool|>` blocks). That's why "tools-on" gives 0/6 in any test where the SFT exists.
- We're locked out of upstream improvements: future flutter_gemma / Gemma 4 chat-template tweaks will reshape what users get at inference, and our SFT will bit-rot.
- The HF/featherless path already follows the canonical OpenAI format. Two divergent contracts = persistent fragility.

## What the migration costs

| Component | Change | Effort |
|---|---|---|
| SFT corpus row format (`data/sft_v2/sft.final.jsonl`) | Script-rewrite: extract inline `<|tool_call>` strings → structured `assistant.tool_calls` arrays. `tools` already passed to `apply_chat_template` in the notebook. | 1 script, maybe 1-2h to write + verify |
| System prompt (`flutter/assets/prompts/system.md`, also `data/sft_v2/...` system_msg) | Drop the wire-format example line. Drop the textual tool list (tokenizer injects). Keep tone + safety language. | <30 min |
| Runtime — `flutter/lib/services/gemma_service.dart` | Flip 3 fields: `tools: tools`, `supportsFunctionCalls: true`, comment update | <5 min |
| Runtime — `flutter/lib/agent/chat_flow.dart` | Delete `parseGemma4ToolCalls` text-parser; consume `FunctionCallResponse` from the SDK path | ~1h |
| HF/featherless path | Already canonical. No change. | 0 |

Total: maybe a half-day, mostly scripted. Cheap compared to the cost of training a second SFT run when we discover bit-rot later.

## Decision

Migrate to canonical SDK-native BEFORE the first SFT run.

Specifically:
1. Write `scripts/convert_corpus_to_canonical.py` — reads `data/sft_v2/sft.final.jsonl`, parses each row's assistant message for `<|tool_call>call:NAME{...}<tool_call|>` envelopes, rewrites them as structured `tool_calls` arrays + `tools: TOOLS`, drops the wire-format example from the system message.
2. Strip wire-format + tool-list from `flutter/assets/prompts/system.md` (keep persona / safety / tone).
3. Flip runtime to `tools: tools`, `supportsFunctionCalls: true`.
4. Delete `parseGemma4ToolCalls` + cleaned-up envelope handling in `chat_flow.dart`. `_extractCalls` returns `FunctionCallResponse` directly.
5. Train SFT on the rewritten corpus.
6. Re-run the 5-scenario smoke + 100-profile sweep. Expect substantial fire-rate lift.

## What this doc supersedes

- [project_gemma4_no_openai_tools.md](../.claude/projects/-Users-amanie-Documents-zekra-ai/memory/project_gemma4_no_openai_tools.md) — its **empirical** finding (tools-on degrades fires on the current model) is correct but its **prescriptive** finding ("MUST pass `tools: const []`") only holds while we keep the non-canonical SFT contract. Once we re-train on canonical rows, the runtime should flip to `tools: <schemas>` and the memory becomes obsolete.
- The "settled 2026-05-15" comment block in [flutter/lib/services/gemma_service.dart](../flutter/lib/services/gemma_service.dart) — same scope: correct for the non-canonical world, will need updating after the migration.

## Open questions

- Does flutter_gemma 0.15's minja render of the `tools` parameter match what `tokenizer.apply_chat_template(messages, tools=TOOLS)` produces at SFT-time? We need byte-for-byte parity. If they diverge, our SFT will still see different tokens than runtime. Worth dumping both renders of the same `(messages, tools)` pair to verify before training.
- Is there a way to retain the wire-format prompt as a *belt-and-braces* during the transition? Possibly include it as a one-line behavior hint at the bottom of the system prompt, alongside the canonical `tools:` declaration — gives the model two reasons to fire.
- HF/featherless path uses different inline `<|tool_call>` parsing in `HfRemoteService`. After migration, the on-device + HF paths converge to canonical — opportunity to delete the divergent code in both places.

## Citations

- Google AI Edge: https://ai.google.dev/gemma/docs/capabilities/text/function-calling-gemma4
- FunctionGemma fine-tuning notebook: search "FunctionGemma fine-tune Unsloth"
- flutter_gemma README (DenisovAV): https://github.com/DenisovAV/flutter_gemma — "Gemma 4 uses `ModelType.gemma4` so its native `<|tool_call>...<tool_call|>` tokens are routed through the LiteRT-LM SDK's chat-template path."
- Canonical Gemma 4 chat template: https://huggingface.co/google/gemma-4-E4B-it/blob/main/chat_template.jinja
- On-device tool-calling design writeup: https://medium.com/google-developer-experts/on-device-function-calling-with-functiongemma-39f7407e5d83
- This session's A/B/C/D probe data: `colab-upload/probe_runs_2026_05_15/{Priya_smoke,Priya_variantB,Priya_variantB_tools_on,Priya_sdk_native}.jsonl`
