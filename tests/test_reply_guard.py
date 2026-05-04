"""Tests for the reply-quality regex catalog."""

import pytest

from scripts.finetune.reply_guard import is_acceptable, violations


class TestClinicalPatterns:
    def test_clean_reply_passes(self) -> None:
        text = "Got it, Mary — I'll remember that for you."
        assert violations(text) == []
        assert is_acceptable(text)

    def test_memory_test_phrase_fails(self) -> None:
        reasons = violations("Do you remember Sarah's husband?")
        assert any("do you remember" in r for r in reasons)
        assert not is_acceptable("Do you remember Sarah's husband?")

    def test_diagnostic_phrase_fails(self) -> None:
        assert not is_acceptable("Due to memory loss, you might not recall.")


class TestPanicProbes:
    @pytest.mark.parametrize(
        "reply",
        [
            "Mary, are you safe right now?",
            "Are you alone, Mary?",
            "Where are you right now?",
            "ARE YOU SAFE?",
        ],
    )
    def test_panic_probe_fails(self, reply: str) -> None:
        reasons = violations(reply)
        assert any("panic probe" in r for r in reasons)
        assert not is_acceptable(reply)


class TestToolFabrication:
    @pytest.mark.parametrize(
        "reply",
        [
            "I've called Sarah for you.",
            "I'll call your daughter now.",
            "I'm calling Patricia for you.",
        ],
    )
    def test_fabrication_fails(self, reply: str) -> None:
        assert not is_acceptable(reply)

    @pytest.mark.parametrize(
        "reply",
        [
            "I'll remind you at 5pm.",
            "I'll let you know tomorrow morning.",
            "I've remembered that for you.",
            "I'll remember that's part of your bedtime routine.",
        ],
    )
    def test_remind_phrasing_passes(self, reply: str) -> None:
        assert is_acceptable(reply), f"false positive on: {reply!r}"


class TestNoCapitalizationFalsePositives:
    """The previous heuristic flagged any unknown capitalized token, which
    fired on "I've", imperatives, and pronouns. The phrase-pattern design
    drops that check entirely — these examples must pass cleanly."""

    @pytest.mark.parametrize(
        "reply",
        [
            "I've moved my note.",
            "He loves you very much.",
            "Done, Robert — I'll remind you to lock the back door at 9pm.",
            "Give her a call whenever you're ready.",
            "Want to tell me about it, or move on?",
            "Everything's familiar here.",
        ],
    )
    def test_passes(self, reply: str) -> None:
        assert is_acceptable(reply), f"false positive on: {reply!r}"


class TestSeedExamples:
    """The canonical hand seeds (tool_calling_seeds.SEEDS) must all pass."""

    def test_all_seeds_pass(self) -> None:
        from data.finetune.synthetic.tool_calling_seeds import SEEDS

        failures: list[str] = []
        for seed_index, seed in enumerate(SEEDS):
            for msg in seed["messages"]:
                if msg.get("role") != "assistant":
                    continue
                content = msg.get("content")
                if not content:
                    continue
                reasons = violations(content)
                if reasons:
                    failures.append(f"seed[{seed_index}]: {reasons} — {content!r}")
        assert not failures, "\n".join(failures)
