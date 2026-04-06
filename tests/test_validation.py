"""Tests for agent output validation and tool result sanitization."""

from backend.agent.validation import (
    sanitize_tool_result,
    validate_response,
)


# --- Output validation (Layer 3) ---


class TestValidateResponse:
    def test_safe_response_passes(self):
        result = validate_response("This is Ahmad, your grandson. He loves football.")
        assert result.is_safe
        assert result.flagged_phrases == []
        assert result.sanitized_text == result.original_text

    def test_banned_phrase_flagged(self):
        result = validate_response("Do you remember Ahmad? He is your grandson.")
        assert not result.is_safe
        assert "do you remember" in result.flagged_phrases
        assert "do you remember" not in result.sanitized_text.lower()

    def test_multiple_banned_phrases(self):
        result = validate_response(
            "You forgot again. Try to remember, you have Alzheimer's."
        )
        assert not result.is_safe
        assert len(result.flagged_phrases) >= 3
        assert "[...]" in result.sanitized_text

    def test_case_insensitive(self):
        result = validate_response("DO YOU RECOGNIZE this person?")
        assert not result.is_safe
        assert "do you recognize" in result.flagged_phrases

    def test_memory_failure_phrases(self):
        for phrase in ["I already told you", "you keep asking", "as I mentioned"]:
            result = validate_response(f"Well, {phrase}, Ahmad is your grandson.")
            assert not result.is_safe, f"Should flag: {phrase}"

    def test_diagnostic_phrases(self):
        for phrase in ["memory loss", "cognitive decline", "your condition"]:
            result = validate_response(f"Due to {phrase}, you might not recall.")
            assert not result.is_safe, f"Should flag: {phrase}"

    def test_condescending_phrases(self):
        result = validate_response("Good job remembering his name!")
        assert not result.is_safe

    def test_partial_match_not_flagged(self):
        # "condition" alone should not trigger "your condition"
        result = validate_response("The weather condition is sunny today.")
        assert result.is_safe


# --- Tool result sanitization (Layer 2) ---


class TestSanitizeToolResult:
    def test_clean_result_unchanged(self):
        text = "Person: Ahmad, relationship: grandson, description: loves football"
        assert sanitize_tool_result(text) == text

    def test_toxic_phrase_redacted(self):
        text = "Note: patient has memory loss and cognitive decline"
        result = sanitize_tool_result(text)
        assert "memory loss" not in result
        assert "cognitive decline" not in result
        assert "[redacted]" in result

    def test_diagnostic_in_graph_data(self):
        text = "Notes: you have Alzheimer's disease, diagnosed 2024"
        result = sanitize_tool_result(text)
        assert "you have alzheimer" not in result.lower()

    def test_conversational_phrases_not_checked(self):
        # "do you recognize" is in output banned list but NOT in KG toxic list
        # because it wouldn't appear in caregiver-authored data
        text = "Memory: do you recognize the park where we played?"
        result = sanitize_tool_result(text)
        assert result == text
