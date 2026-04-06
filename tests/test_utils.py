"""Tests for shared utilities."""

import json
from pathlib import Path

from pydantic import BaseModel

from backend.utils import load_json, load_jsonl, slugify


class TestSlugify:
    def test_basic(self):
        assert slugify("Hello World") == "hello_world"

    def test_url_path(self):
        assert slugify("/photos/ahmad/childhood/") == "photos_ahmad_childhood"

    def test_special_chars(self):
        assert slugify("access-to-healthcare") == "access_to_healthcare"

    def test_strips_edges(self):
        assert slugify("___test___") == "test"


class TestLoadJson:
    def test_missing_file(self, tmp_path: Path):
        assert load_json(tmp_path / "nope.json") == {}

    def test_missing_file_with_default(self, tmp_path: Path):
        assert load_json(tmp_path / "nope.json", default={"a": 1}) == {"a": 1}

    def test_valid_file(self, tmp_path: Path):
        f = tmp_path / "test.json"
        f.write_text('{"key": "value"}')
        assert load_json(f) == {"key": "value"}


class _TestModel(BaseModel):
    id: str
    name: str


class TestLoadJsonl:
    def test_missing_file(self, tmp_path: Path):
        assert load_jsonl(tmp_path / "nope.jsonl", _TestModel) == []

    def test_valid_file(self, tmp_path: Path):
        f = tmp_path / "test.jsonl"
        f.write_text('{"id": "1", "name": "A"}\n{"id": "2", "name": "B"}\n')
        result = load_jsonl(f, _TestModel)
        assert len(result) == 2
        assert result[0].id == "1"
        assert result[1].name == "B"
