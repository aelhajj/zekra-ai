"""Tests for the memory layer: decay, store, recall."""

import datetime as dt

from backend.graph.store import GraphStore
from backend.memory.decay import freshness_tier, recall_score
from backend.memory.recall import recall_topic
from backend.memory.store import create_note
from backend.models.graph import DecayCategory, FreshnessTier, NoteCreate


def _note(topic: str, content: str, **extra) -> NoteCreate:
    return NoteCreate(topic=topic, content=content, **extra)


class TestDecay:
    def test_volatile_fresh(self):
        observed = dt.datetime.now() - dt.timedelta(hours=1)
        assert freshness_tier(observed, DecayCategory.VOLATILE) == FreshnessTier.FRESH

    def test_volatile_hedge(self):
        observed = dt.datetime.now() - dt.timedelta(hours=12)
        assert freshness_tier(observed, DecayCategory.VOLATILE) == FreshnessTier.HEDGE

    def test_volatile_stale(self):
        observed = dt.datetime.now() - dt.timedelta(hours=30)
        assert freshness_tier(observed, DecayCategory.VOLATILE) == FreshnessTier.STALE

    def test_slow_decay_fresh(self):
        observed = dt.datetime.now() - dt.timedelta(days=1)
        assert freshness_tier(observed, DecayCategory.SLOW_DECAY) == FreshnessTier.FRESH

    def test_slow_decay_hedge(self):
        observed = dt.datetime.now() - dt.timedelta(days=4)
        assert freshness_tier(observed, DecayCategory.SLOW_DECAY) == FreshnessTier.HEDGE

    def test_slow_decay_stale(self):
        observed = dt.datetime.now() - dt.timedelta(days=10)
        assert freshness_tier(observed, DecayCategory.SLOW_DECAY) == FreshnessTier.STALE

    def test_permanent_always_fresh(self):
        observed = dt.datetime.now() - dt.timedelta(days=365)
        assert freshness_tier(observed, DecayCategory.PERMANENT) == FreshnessTier.FRESH

    def test_event_always_fresh(self):
        observed = dt.datetime.now() - dt.timedelta(days=30)
        assert freshness_tier(observed, DecayCategory.EVENT) == FreshnessTier.FRESH


class TestRecallScore:
    def test_recent_single_occurrence(self):
        score = recall_score(1, dt.datetime.now())
        assert score > 0.9

    def test_old_single_occurrence(self):
        score = recall_score(1, dt.datetime.now() - dt.timedelta(days=2))
        assert score < 0.4

    def test_frequency_beats_recency(self):
        recent = dt.datetime.now() - dt.timedelta(hours=1)
        old = dt.datetime.now() - dt.timedelta(days=1)
        assert recall_score(5, old) > recall_score(1, recent)

    def test_recency_beats_low_frequency(self):
        recent = dt.datetime.now()
        very_old = dt.datetime.now() - dt.timedelta(days=7)
        assert recall_score(3, recent) > recall_score(2, very_old)


class TestStoreAndRecall:
    def test_store_creates_entry(self, store: GraphStore):
        note = create_note(store, _note("keys_location", "on the counter"))
        assert note.id.startswith("note_")
        rows = store.query("MATCH (n:Note) RETURN n.id, n.topic, n.content")
        assert len(rows) == 1

    def test_store_multiple_same_topic(self, store: GraphStore):
        create_note(store, _note("keys_location", "on the counter"))
        create_note(store, _note("keys_location", "on the table"))
        create_note(store, _note("keys_location", "on the counter"))
        rows = store.query("MATCH (n:Note) RETURN n.id")
        assert len(rows) == 3

    def test_recall_empty(self, store: GraphStore):
        results = recall_topic(store, "keys")
        assert results == []

    def test_recall_single_entry(self, store: GraphStore):
        create_note(store, _note("keys_location", "on the counter"))
        results = recall_topic(store, "keys_location")
        assert len(results) == 1
        assert results[0].content == "on the counter"
        assert results[0].is_current
        assert results[0].count == 1

    def test_recall_frequency_ranking(self, store: GraphStore):
        create_note(store, _note("keys_location", "on the counter"))
        create_note(store, _note("keys_location", "on the table"))
        create_note(store, _note("keys_location", "on the counter"))
        create_note(store, _note("keys_location", "on the counter"))

        results = recall_topic(store, "keys_location")
        assert len(results) == 2
        assert results[0].content == "on the counter"
        assert results[0].is_current
        assert results[0].count == 3
        assert results[1].content == "on the table"
        assert not results[1].is_current
        assert results[1].count == 1

    def test_recall_expired_event_filtered(self, store: GraphStore):
        create_note(
            store,
            _note(
                "appointment",
                "dentist at 3pm",
                category=DecayCategory.EVENT,
                event_expires=dt.datetime.now() - dt.timedelta(days=1),
            ),
        )
        results = recall_topic(store, "appointment")
        assert results == []

    def test_recall_active_event_not_filtered(self, store: GraphStore):
        create_note(
            store,
            _note(
                "appointment",
                "dentist at 3pm",
                category=DecayCategory.EVENT,
                event_expires=dt.datetime.now() + dt.timedelta(days=1),
            ),
        )
        results = recall_topic(store, "appointment")
        assert len(results) == 1
