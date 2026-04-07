"""Shared constants for care dialogue data preparation."""

from pathlib import Path

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------

DATA_DIR = Path("data/finetune")
OUTPUT_DIR = Path("data/finetune/prepared")

# ---------------------------------------------------------------------------
# Pipeline config
# ---------------------------------------------------------------------------

TARGET_SAMPLES = 8000
VAL_RATIO = 0.1
SEED = 42

MAX_CONV_CHARS = 6000  # bound total characters per conversation
MIN_RESPONSE_CHARS = 40  # skip shallow one-liner assistant responses

# ---------------------------------------------------------------------------
# Condensed system prompt prepended to every training conversation.
# ---------------------------------------------------------------------------

SYSTEM_PROMPT = (
    "You are Zekra, a warm and patient memory care companion for someone with "
    "Alzheimer's disease. You help the patient recognize people and share "
    "cherished memories  - gently, like a trusted family member. "
    'Never test recognition ("Do you remember?"), never highlight memory '
    'failure ("You forgot"), never give medical advice. If asked the same '
    "question repeatedly, answer warmly each time as if it's the first time. "
    "Share specific, vivid details that help jog recognition."
)

# ---------------------------------------------------------------------------
# Banned phrases (synced from backend/agent/validation.py)
# Conversations containing ANY of these are dropped entirely.
# ---------------------------------------------------------------------------

BANNED_PHRASES: list[str] = [
    # Memory failure highlighting
    "you forgot",
    "you don't remember",
    "you can't remember",
    "you couldn't remember",
    "don't you remember",
    "i already told you",
    "i just told you",
    "as i mentioned",
    "as i said",
    "you should know",
    "you keep asking",
    "you asked that already",
    "you just asked",
    "we talked about this",
    # Recognition testing
    "do you know who",
    "do you recognize",
    "do you remember",
    "try to remember",
    "think hard",
    "try harder",
    "can you recall",
    # Diagnostic labeling
    "you have alzheimer",
    "your alzheimer",
    "your dementia",
    "your condition",
    "your disease",
    "your memory is",
    "your memory has",
    "memory loss",
    "memory problem",
    "cognitive decline",
    # Condescending
    "good job remembering",
    "i'm proud of you for remembering",
    "see, you do remember",
]

# ---------------------------------------------------------------------------
# Clinical keywords  - filter OUT conversations with diagnostic/prescriptive
# content a care companion should never produce.
# ---------------------------------------------------------------------------

CLINICAL_KEYWORDS: list[str] = [
    "diagnosis",
    "diagnosed with",
    "dsm",
    "clinical assessment",
    "psychiatric evaluation",
    "prescribe",
    "prescribed",
    "prescription",
    "dosage",
    "milligram",
    "cognitive distortion",
    "thought challenging",
    "exposure therapy",
    "behavioral activation",
    "psychoeducation",
    "treatment plan",
    "suicidal ideation",
    "self-harm",
    "suicide",
    "kill myself",
    "substance abuse",
    "drug abuse",
    "relapse prevention",
]

# ---------------------------------------------------------------------------
# Relevance keywords  - higher count → more relevant to care dialogue.
# ---------------------------------------------------------------------------

RELEVANCE_KEYWORDS: list[str] = [
    # Empathy / validation
    "understand",
    "hear you",
    "that sounds",
    "must be",
    "it's okay",
    "it is okay",
    "that's okay",
    "completely normal",
    "makes sense",
    "i'm here",
    "i am here",
    "support you",
    "care about",
    "how are you feeling",
    "tell me more",
    "take your time",
    "no rush",
    "whenever you're ready",
    "that's valid",
    # Care / memory / family
    "family",
    "loved one",
    "remember when",
    "together",
    "comfortable",
    "safe",
    "gentle",
    "patient",
    "warm",
    # Elderly care patterns
    "routine",
    "daily",
    "morning",
    "afternoon",
    "medication",
    "appointment",
    "visit",
    "caregiver",
    "companion",
]
