# Zekra — A Digital Life Story Book for Alzheimer's, Running Entirely On-Device

*Gemma 4 + a family knowledge graph + on-device face recognition on a Pixel 9 Pro. No cloud. Photos never leave the phone.*

*Submitted to the **Impact Track — Health & Sciences**, and eligible for the **Special Technology Tracks for LiteRT and Unsloth**.*

---

## Why we built this

My sister and I built Zekra for our grandmother. We watched her go through Alzheimer's, and we carry the quiet worry that one day we might too. That fear sits behind every design choice in this app: we are not building for a stranger. We are building for someone we loved and, eventually, possibly, for ourselves.

We are far from alone.

## The problem

55 million people live with dementia worldwide. The number doubles every twenty years. For Alzheimer's specifically, **recognition fails before recall**: a grandmother sees her grandson's face and feels something familiar, but the name and the story are out of reach. The standard impulse — "do you remember him?" — is exactly wrong. Every dementia-care authority warns against it. The DAWN Method puts it bluntly: asking someone with dementia to recognize you through memory is "the same as asking someone who is deaf to hear" ([DAWN](https://thedawnmethod.com/dementia-and-not-recognizing-spouse-or-family/)). Tom Kitwood's *Dementia Reconsidered* (1997) called this pattern "malignant social psychology" — a setup that creates failure, guilt, and fear.

Zekra is built on the opposite principle: **never quiz, just tell.**

## What Zekra does

A caregiver — usually a son, daughter, or partner — sits down with the patient and slowly builds a picture of the family on the phone: who everyone is, how they are related, the photos that matter, the stories worth telling. Then they hand the phone back.

The patient lifts the phone. They point the camera at someone in front of them. Zekra warmly tells the story:

> *"This is your grandson Ahmad. Last summer you took him to the park and he laughed at the ducks."*

No "do you remember." No quiz. Just sharing.

The app has two modes. **Patient mode** is the one that's always visible — large fonts, warm colours, only two tabs (Today and Stories), with chat one tap away. We deliberately collapsed the navigation down: AbilityNet's *Designing for Dementia* warns that extra tiles dilute single-task focus and every destination is a recall burden, so a third "Chat" tab was removed in favour of one fat talk button on Today. There are no settings, no menus, nothing to break. **Caregiver mode** is hidden behind a long press on the patient header and a short PIN. The mode-switch is the most-tested piece of UX in the app: hidden enough that a confused patient can't stumble into it, recoverable enough that a tired caregiver can. Idle for a few minutes and the phone slides back to patient mode on its own. The patient never sees anything they shouldn't.

## How it works

Zekra is a Flutter app. Everything lives on the phone. There is no backend, no cloud, no account. The family graph is stored in a small embedded database; photos sit in the app's private folder; nothing is uploaded.

When the patient points the camera at a face, three things happen in sequence. A face detector finds the face in the frame. A face-recognition model (ArcFace) turns it into a 512-dimensional fingerprint. That fingerprint is matched against the family graph using fast vector search. The closest match — if there is a confident one — is handed to Gemma 4, which assembles the relationship and the story into a warm sentence the patient hears out loud.

The relationship in that sentence — *"your grandson"*, *"your daughter-in-law"*, *"your great-niece"* — is **derived, not stored as a label**. The graph only stores atomic edges: parent of, spouse of, sibling of. A short walk through those edges reconstructs every kinship phrase at speech time. Rename a person and the labels follow. Add a stepmother and the in-law chains rewrite themselves. The whole thing survives second marriages, divorces, and adopted children gracefully — because relationships are a graph, not a string.

## How Gemma 4 is used

Gemma 4 E2B runs on-device through LiteRT, GPU-accelerated on the Pixel 9 Pro's Tensor G4 chip. The bundle is around 2.84 GB on disk. The smaller variant wasn't a default — we tried E4B first and lost both ways: at any precision high enough to preserve the model's persona and instruction-following, the bundle ran out of memory loading the GPU delegate; at the smaller quantization recipes that fit, the model degraded to the point that an int8 E2B was better on every metric we cared about. Mobile inference today rewards the variant that survives quantization, not the one with more parameters, and shipping a model the user can actually trust mattered more than shipping the bigger number.

The model isn't doing the face matching — embeddings handle that better and cheaper. What Gemma 4 does uniquely well is **structured tool use**: it decides whether to identify the person in front of the patient, recall a memory, log a medication dose, set a reminder, summarize the day, fetch where they are or who's with them, or just answer the question. Twelve tools are exposed across identification, recall, scheduling, medication, orientation, note-taking, and help; the model picks one and the app executes it deterministically. We chose this *router* pattern over a single end-to-end agent loop because small models are reliable when decisions are decomposed, not when you ask them to reason and act in one shot — a finding NVIDIA's recent SLM-agent paper made formal.

A practical note: Gemma 4 emits its own native tool-call wire format, but the Flutter library we use doesn't parse it yet, so we intercept the stream and parse it ourselves. It's a small bridge but it unlocks the whole agent.

One lesson learned the slow way: when Gemma 4's chat output started "drifting" after several turns, the fix was to trim the KV cache, not enlarge the context window. The cache, not the window, was the constraint.

## The hardest part: getting Gemma 4 onto a phone properly

The single biggest engineering effort in this project was getting a fine-tuned Gemma 4 running on a Pixel through LiteRT. Google ships a working bundle for the base model, but the public tooling for *your own* fine-tuned bundle — vision tower, sentinels, metadata, GPU delegation — wasn't quite ready. We filled in the gaps.

The journey, told briefly: a first attempt produced a bundle that ran on the phone's CPU at fourteen-second response latency. Pushing it to the GPU failed in a way that took days to diagnose: the LoRA fine-tuning had left dozens of leftover multiplication operations that the GPU delegate refused. Hours of post-export "folding" attempts hit version-skew bugs in TensorFlow's bundled schema and wiped the model weights. The actual fix was a single export flag, inherited from a tutorial without ever being tested off — turn it off, and the compiler folds the residuals at export time. The bundle dropped from 3.2 GB to 2.84 GB and loaded with **every node fully delegated on the GPU**, single partition, no CPU fallback. Full write-up — every dead end and the working recipe — is in [`docs/fine-tuned-gemma4-on-device.md`](https://github.com/aelhajj/zekra-ai/blob/master/docs/fine-tuned-gemma4-on-device.md).

## Why this approach is safe

Zekra sits in a well-evidenced therapeutic category. The Cochrane review ([Woods et al., 2018](https://www.cochranelibrary.com/cdsr/doi/10.1002/14651858.CD001120.pub3/full)), 22 randomized controlled trials and 1,972 participants, found reminiscence therapy delivers small but significant benefits to cognition, communication, and mood — with **no adverse effects reported across any of the 22 trials**. The 2025 [DEMENTIA-PLAN](https://arxiv.org/html/2503.20950v1) paper showed that adding a memory-focused knowledge graph to a language model raises empathy scores in care interactions from 7.56 to 8.40 on a 10-point scale.

Accessibility follows AbilityNet's [Designing for Dementia](https://abilitynet.org.uk/factsheets/designing-dementia) guidance: sans-serif typography, large touch targets, persistent input labels, biometric or PIN authentication instead of passwords, single-task focus per screen, no auto-advancing carousels. Patient mode is voice-friendly: the phone reads Zekra's replies aloud, and the patient can hold a button and speak instead of typing. Photos never leave the device, which makes the privacy posture the simplest possible: there is nothing to leak because there is nowhere to leak it to.

## What's next

- **Finishing the fine-tune we built.** The LoRA loads and generates on the phone, but quality validation is still in progress, so the demo ships the base Gemma 4 E4B model. The dialogue fine-tune is hand-seeded with 36 prompts, 34 of which a separate language-model judge accepted as appropriately warm. Closing the validation gap is next.
- **Voice-first interaction across every screen**, not just chat.
- **Calendar sync** so a caregiver's reminders appear on the patient's home.
- **Cross-age face recognition** — the hardest open problem in face recognition for older faces, which is recognizing a grandparent from a photo of them at twenty years old.

## Dedication

*Zekra means **memento** in Arabic. For our grandmother — and, one day, perhaps for ourselves.*
