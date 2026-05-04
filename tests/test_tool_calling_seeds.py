"""Tests for the seed-format helpers used by the tool-calling fine-tune.

Covers `_format_distance`, `format_location`, `system_prompt`, and the
JSONL-loader behaviour that exposes Gemma-generated candidates as
`SEEDS_GENERATED`/`ALL_SEEDS`.
"""

import json
import re

import pytest

from data.finetune.synthetic import tool_calling_seeds as seeds_module
from data.finetune.synthetic.tool_calling_seeds import (
    ALL_SEEDS,
    PATIENT_POOL,
    SEEDS,
    SEEDS_GENERATED,
    STEP_MAP_HOME,
    STEP_PRESENCE,
    STEP_REFLECT,
    _format_distance,
    format_location,
    step_caregiver,
    step_created,
    step_duplicate_check,
    system_prompt,
)


class TestFormatDistance:
    def test_integer_km_drops_decimal(self):
        assert _format_distance(1) == "1 km"
        assert _format_distance(5.0) == "5 km"
        assert _format_distance(30) == "30 km"

    def test_fractional_km_keeps_one_decimal(self):
        assert _format_distance(0.5) == "0.5 km"
        assert _format_distance(1.5) == "1.5 km"
        assert _format_distance(12.9) == "12.9 km"

    def test_no_singular_special_case(self):
        # We deliberately don't say "1 kilometre" — terse is fine for prose
        assert _format_distance(1) == "1 km"


class TestFormatLocation:
    def test_home(self):
        assert format_location("home") == "home"

    def test_no_location(self):
        assert format_location("no_location") == "location unavailable"

    def test_at_place_family_home(self):
        place = {
            "label": "Sarah's",
            "kind": "family_home",
            "relation": "daughter",
            "distance_km": 5.1,
        }
        out = format_location("at_place", place=place)
        assert "Sarah's" in out
        assert "daughter's home" in out
        assert "5.1 km" in out

    def test_at_place_doctor_includes_specialty(self):
        place = {
            "label": "Dr. Patel office",
            "kind": "doctor",
            "specialty": "cardiologist",
            "distance_km": 4.8,
        }
        out = format_location("at_place", place=place)
        assert "cardiologist" in out
        assert "4.8 km" in out

    def test_at_place_each_kind_renders(self):
        # Smoke-test all supported kinds (not raising = success)
        kinds = [
            ("grocery", {}),
            ("park", {}),
            ("church", {}),
            ("mosque", {}),
            ("gurdwara", {}),
            ("synagogue", {}),
            ("community_center", {}),
            ("book_club", {}),
            ("pharmacy", {}),
        ]
        for kind, extra in kinds:
            place = {"label": "Some Place", "kind": kind, "distance_km": 1.0, **extra}
            out = format_location("at_place", place=place)
            assert "Some Place" in out
            assert "1 km" in out

    def test_unknown_kind_raises(self):
        with pytest.raises(ValueError, match="unknown location kind"):
            format_location("teleporting")

    def test_unknown_place_kind_raises(self):
        place = {"label": "X", "kind": "spaceport", "distance_km": 1.0}
        with pytest.raises(ValueError, match="unknown place kind"):
            format_location("at_place", place=place)

    def test_at_place_requires_place(self):
        with pytest.raises(AssertionError):
            format_location("at_place")

    def test_near_unknown_requires_distance(self):
        with pytest.raises(AssertionError):
            format_location("near_unknown")

    def test_near_unknown_format(self):
        out = format_location("near_unknown", distance_km=0.7)
        assert out == "0.7 km from home (unknown location)"

    def test_far_unknown_rounds_to_integer(self):
        out = format_location("far_unknown", distance_km=27.4)
        assert out == "27 km from home (unknown location)"


class TestSystemPrompt:
    def test_includes_patient_name_and_bio(self):
        patient = PATIENT_POOL[0]
        prompt = system_prompt(patient)
        assert patient["name"] in prompt
        assert patient["bio"] in prompt

    def test_default_state_context_message_when_empty(self):
        patient = PATIENT_POOL[0]
        prompt = system_prompt(patient, state_context="")
        assert "No active reminders or recent notes." in prompt

    def test_custom_state_context_inlined(self):
        patient = PATIENT_POOL[0]
        prompt = system_prompt(
            patient,
            state_context="Recent note: glasses on the kitchen counter (2h ago).",
        )
        assert "glasses on the kitchen counter" in prompt
        assert "No active reminders" not in prompt

    def test_now_and_location_substituted(self):
        patient = PATIENT_POOL[0]
        prompt = system_prompt(
            patient,
            now="Monday, May 1 2026 at 9:30 am",
            location="0.7 km from home (unknown location)",
        )
        assert "Monday, May 1 2026 at 9:30 am" in prompt
        assert "0.7 km from home (unknown location)" in prompt

    def test_pool_renders_for_every_patient(self):
        # Catches missing/typo keys in PATIENT_POOL after expansions
        for patient in PATIENT_POOL:
            prompt = system_prompt(patient)
            assert patient["name"] in prompt

    def test_no_imperial_units_leak_into_prompt(self):
        # Hard guard against regression on the metric switch.
        patient = PATIENT_POOL[0]
        location_at = format_location("at_place", place=patient["places"][0])
        prompt = system_prompt(patient, location=location_at)
        assert "miles" not in prompt
        assert "mile" not in prompt


class TestPatientPool:
    def test_every_place_has_distance_km(self):
        for patient in PATIENT_POOL:
            for place in patient["places"]:
                assert "distance_km" in place, f"{patient['name']} place {place}"
                assert "distance_mi" not in place

    def test_no_imperial_field_anywhere(self):
        # Snapshot guard: the bulk converter shouldn't have left strays
        flat = json.dumps(PATIENT_POOL)
        assert '"distance_mi"' not in flat
        assert "miles" not in flat


class TestGeneratedSeeds:
    def test_all_seeds_combines_hand_and_generated(self):
        assert len(ALL_SEEDS) == len(SEEDS) + len(SEEDS_GENERATED)

    def test_seeds_generated_only_includes_complete_examples(self):
        for example in SEEDS_GENERATED:
            messages = example["messages"]
            has_tool_call = any(m.get("tool_calls") for m in messages)
            has_tool_response = any(m.get("role") == "tool" for m in messages)
            has_final_reply = any(
                m.get("role") == "assistant"
                and m.get("content")
                and not m.get("tool_calls")
                for m in messages
            )
            if has_tool_call:
                assert has_tool_response, f"truncated tool-call example: {example}"
                assert has_final_reply, f"missing final reply: {example}"
            else:
                assert has_final_reply

    def test_every_generated_seed_has_tools_list(self):
        for example in SEEDS_GENERATED:
            assert "tools" in example
            assert isinstance(example["tools"], list)
            assert len(example["tools"]) >= 1


class TestLoadCompleteSeedsMissingFile:
    def test_returns_empty_when_candidates_file_missing(self, tmp_path, monkeypatch):
        # Point the loader at a non-existent file; expect graceful empty.
        monkeypatch.setattr(seeds_module, "_CANDIDATES_PATH", tmp_path / "nope.jsonl")
        assert seeds_module._load_complete_seeds() == []


class TestSeedReplyPrinciples:
    """Patient-facing prose must not violate Zekra's clinical principles.

    Per docs/research-literature-review.md: never highlight memory failure,
    never quiz orientation, never reference what the patient said earlier.
    The model's reply on a duplicate-check should sound indistinguishable
    from a fresh confirmation.
    """

    # Phrases that imply "you forgot / you repeated yourself / let me probe
    # what you remember or where you are." Matched case-insensitively across
    # all assistant replies. Allows "I'll remember that for you" (model
    # committing to remember on the patient's behalf — the make_note pattern).
    BANNED_PATTERNS = [
        re.compile(r"\balready\s+(have|set|saved|told|said|asked|mentioned)\b", re.I),
        re.compile(r"\b(you\s+just|like\s+you\s+said|earlier\s+you|before\s+you)\b", re.I),
        re.compile(r"\b(do\s+you\s+remember|remember\s+when\s+you)\b", re.I),
        re.compile(r"\byou\s+(remember|recall)\b", re.I),
        re.compile(r"\b(what|something).{0,15}\byou\s+(remember|recall)\b", re.I),
        re.compile(r"\b(forgot|forgotten|forgetting)\b", re.I),
        # Model can't dial — encourage the patient, don't claim to call
        re.compile(r"\b(want|would\s+you\s+like)\s+me\s+to\s+(call|ring|dial)\b", re.I),
        re.compile(r"\blet'?s\s+(call|ring|dial)\s+\w+\s+together\b", re.I),
        re.compile(r"\bI(?:'ll| will)\s+(call|ring|dial)\s+(her|him|them)\b", re.I),
    ]

    @staticmethod
    def _assistant_replies(seeds):
        for example in seeds:
            for m in example["messages"]:
                if m.get("role") == "assistant" and m.get("content") and not m.get("tool_calls"):
                    yield m["content"]

    def test_no_memory_failure_highlights_in_seeds(self):
        for reply in self._assistant_replies(SEEDS):
            for pattern in self.BANNED_PATTERNS:
                assert not pattern.search(reply), (
                    f"reply violates 'never highlight memory failure' principle: {reply!r} "
                    f"(matched {pattern.pattern})"
                )

    def test_no_memory_failure_highlights_in_generated_seeds(self):
        for reply in self._assistant_replies(SEEDS_GENERATED):
            for pattern in self.BANNED_PATTERNS:
                assert not pattern.search(reply), (
                    f"generated reply violates principle: {reply!r} "
                    f"(matched {pattern.pattern})"
                )


class TestSeedDispatcherStrings:
    """Every STEP= tool message in SEEDS must equal a canonical helper output.

    The Dart `seed_dispatcher_compat_test` proves the helper outputs match
    the live dispatcher via the JSONL conversion path. Transitively, if
    SEEDS uses only helper outputs, SEEDS matches the dispatcher too.
    """

    @staticmethod
    def _step_messages(seeds):
        for example in seeds:
            for m in example["messages"]:
                if m.get("role") != "tool":
                    continue
                content = m.get("content", "")
                if content.startswith("STEP="):
                    yield content

    def test_presence_strings_match_helper(self):
        for content in self._step_messages(SEEDS):
            if content.startswith("STEP=presence"):
                assert content == STEP_PRESENCE

    def test_reflect_strings_match_helper(self):
        for content in self._step_messages(SEEDS):
            if content.startswith("STEP=reflect"):
                assert content == STEP_REFLECT

    def test_map_home_strings_match_helper(self):
        for content in self._step_messages(SEEDS):
            if content.startswith("STEP=map_home"):
                assert content == STEP_MAP_HOME

    def test_caregiver_strings_resolve_to_real_phones(self):
        valid_phones = {p["caregiver_phone"] for p in PATIENT_POOL}
        for content in self._step_messages(SEEDS):
            if not content.startswith("STEP=caregiver"):
                continue
            phone_match = re.search(r"Caregiver phone: (\S+)", content)
            assert phone_match, f"caregiver step has no phone line: {content}"
            phone = phone_match.group(1)
            assert phone in valid_phones, f"unknown phone {phone} in seed"
            assert content == step_caregiver(phone)

    def test_created_strings_match_helper(self):
        for content in self._step_messages(SEEDS):
            if not content.startswith("STEP=created"):
                continue
            match = re.search(r"Reminder set: (.+) at (\S+)", content)
            assert match, f"created step missing title/iso: {content}"
            title, iso = match.group(1), match.group(2)
            assert content == step_created(title, iso)

    def test_duplicate_check_strings_match_helper(self):
        for content in self._step_messages(SEEDS):
            if not content.startswith("STEP=duplicate_check"):
                continue
            # Extract the (title, iso) pairs from the bullet list
            matches = re.findall(r"^- (.+) at (\S+)$", content, re.MULTILINE)
            assert matches, f"duplicate_check missing match list: {content}"
            assert content == step_duplicate_check(matches)
