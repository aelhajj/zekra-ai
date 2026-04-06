"""Tests for LLM JSON salvage."""

import json

import pytest

from backend.llm.json_salvage import salvage_json


class TestDirectParse:
    def test_clean_object(self):
        assert salvage_json('{"a": 1}') == {"a": 1}

    def test_clean_array(self):
        assert salvage_json("[1, 2, 3]") == [1, 2, 3]

    def test_nested(self):
        assert salvage_json('{"a": {"b": [1, 2]}}') == {"a": {"b": [1, 2]}}

    def test_whitespace(self):
        assert salvage_json('  \n  {"a": 1}  \n  ') == {"a": 1}


class TestFencedBlocks:
    def test_json_fence(self):
        raw = '```json\n{"a": 1}\n```'
        assert salvage_json(raw) == {"a": 1}

    def test_plain_fence(self):
        raw = '```\n{"a": 1}\n```'
        assert salvage_json(raw) == {"a": 1}

    def test_fence_with_surrounding_text(self):
        raw = 'Here is the result:\n```json\n{"a": 1}\n```\nDone.'
        assert salvage_json(raw) == {"a": 1}


class TestTruncated:
    def test_missing_closing_brace(self):
        assert salvage_json('{"a": [{"b": 1}') == {"a": [{"b": 1}]}

    def test_missing_closing_bracket(self):
        assert salvage_json('{"a": [1, 2') == {"a": [1, 2]}

    def test_unclosed_fence(self):
        raw = '```json\n{"a": 1}'
        assert salvage_json(raw) == {"a": 1}


class TestErrors:
    def test_empty(self):
        with pytest.raises(json.JSONDecodeError):
            salvage_json("")

    def test_no_json(self):
        with pytest.raises(json.JSONDecodeError):
            salvage_json("no json here at all")

    def test_whitespace_only(self):
        with pytest.raises(json.JSONDecodeError):
            salvage_json("   \n\t  ")
