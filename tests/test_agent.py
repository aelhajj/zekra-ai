"""Tests for the LangGraph agent's validate retry loop."""

from langchain_core.messages import AIMessage, HumanMessage, RemoveMessage
from langgraph.graph import END

from backend.agent.graph import (
    MAX_VALIDATE_RETRIES,
    route_from_validate,
    validate_node,
)


def _feedback(content: str = "dummy", msg_id: str = "fb1") -> HumanMessage:
    return HumanMessage(
        content=content,
        id=msg_id,
        additional_kwargs={"validation_feedback": True},
    )


def _count_feedback(messages: list) -> int:
    return sum(
        1
        for msg in messages
        if isinstance(msg, HumanMessage)
        and msg.additional_kwargs.get("validation_feedback")
    )


class TestValidateNodeSafeCase:
    def test_safe_reply_passes_through_cleanly(self):
        state = {
            "messages": [
                HumanMessage(content="hi", id="h1"),
                AIMessage(content="Hello, lovely to see you.", id="ai1"),
            ],
        }

        update = validate_node(state)

        assert update["messages"] == []
        assert update["validate_retries"] == 0

    def test_safe_reply_cleans_up_leftover_feedback(self):
        state = {
            "messages": [
                HumanMessage(content="hi", id="h1"),
                _feedback(msg_id="fb1"),
                AIMessage(content="Hello, lovely to see you.", id="ai2"),
            ],
            "validate_retries": 1,
        }

        update = validate_node(state)

        assert [type(m).__name__ for m in update["messages"]] == ["RemoveMessage"]
        assert update["messages"][0].id == "fb1"
        assert update["validate_retries"] == 0


class TestValidateNodeRetry:
    def test_flagged_reply_injects_feedback_and_bumps_counter(self):
        flagged = AIMessage(
            content="Do you remember when we sat in the garden?", id="ai1"
        )
        state = {
            "messages": [HumanMessage(content="tell me a story", id="h1"), flagged],
        }

        update = validate_node(state)

        assert update["validate_retries"] == 1
        # Expect: remove flagged AI, append feedback HumanMessage
        assert isinstance(update["messages"][0], RemoveMessage)
        assert update["messages"][0].id == "ai1"
        assert isinstance(update["messages"][1], HumanMessage)
        assert update["messages"][1].additional_kwargs.get("validation_feedback") is True
        assert "do you remember" in update["messages"][1].content.lower()

    def test_flagged_reply_mentions_all_flagged_phrases_in_feedback(self):
        flagged = AIMessage(
            content="Do you remember? You forgot again.", id="ai1"
        )
        state = {"messages": [HumanMessage(content="...", id="h1"), flagged]}

        update = validate_node(state)

        feedback_content = update["messages"][1].content.lower()
        assert "do you remember" in feedback_content
        assert "you forgot" in feedback_content


class TestValidateNodeCapHit:
    def test_cap_hit_uses_sanitized_floor(self):
        flagged = AIMessage(
            content="Do you remember the garden?", id="ai_final"
        )
        state = {
            "messages": [
                HumanMessage(content="story?", id="h1"),
                _feedback(msg_id="fb1"),
                _feedback(msg_id="fb2"),
                flagged,
            ],
            "validate_retries": MAX_VALIDATE_RETRIES,
        }

        update = validate_node(state)

        assert update["validate_retries"] == 0

        removed_ids = {m.id for m in update["messages"] if isinstance(m, RemoveMessage)}
        assert "fb1" in removed_ids
        assert "fb2" in removed_ids
        assert "ai_final" in removed_ids

        final_ai = [m for m in update["messages"] if isinstance(m, AIMessage)]
        assert len(final_ai) == 1
        # Sanitized floor replaces "do you remember" with the redaction marker
        assert "do you remember" not in final_ai[0].content.lower()
        assert "[...]" in final_ai[0].content


class TestRouteFromValidate:
    def test_routes_to_reply_when_last_is_human_feedback(self):
        state = {
            "messages": [
                HumanMessage(content="hi", id="h1"),
                _feedback(msg_id="fb1"),
            ]
        }
        assert route_from_validate(state) == "reply"

    def test_routes_to_end_when_last_is_ai(self):
        state = {
            "messages": [
                HumanMessage(content="hi", id="h1"),
                AIMessage(content="clean reply", id="ai1"),
            ]
        }
        assert route_from_validate(state) == END


class TestValidateNodeNonAIFinal:
    def test_non_ai_final_message_is_noop(self):
        state = {
            "messages": [HumanMessage(content="hi", id="h1")],
        }
        update = validate_node(state)
        assert update == {"messages": []}

    def test_empty_ai_content_is_noop(self):
        state = {
            "messages": [
                HumanMessage(content="hi", id="h1"),
                AIMessage(content="", id="ai1"),
            ],
        }
        update = validate_node(state)
        assert update == {"messages": []}
