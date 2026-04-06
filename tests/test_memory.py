"""Tests for the memory layer: decay, store, recall."""

import datetime as dt

import kglite

from backend.memory.decay import freshness_tier, recall_score
from backend.memory.recall import recall_topic
from backend.memory.store import store_observation
from backend.config import Settings
from backend.models.graph import DecayCategory, FreshnessTier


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
        now = dt.datetime.now()
        score = recall_score(1, now)
        assert score > 0.9  # count=1, recency~1.0

    def test_old_single_occurrence(self):
        old = dt.datetime.now() - dt.timedelta(days=2)
        score = recall_score(1, old)
        assert score < 0.4  # count=1, recency~0.33

    def test_frequency_beats_recency(self):
        recent = dt.datetime.now() - dt.timedelta(hours=1)
        old = dt.datetime.now() - dt.timedelta(days=1)
        # 1 recent vs 5 old — frequency should win
        assert recall_score(5, old) > recall_score(1, recent)

    def test_recency_beats_low_frequency(self):
        recent = dt.datetime.now()
        very_old = dt.datetime.now() - dt.timedelta(days=7)
        # 3 recent vs 2 very old — recency should help
        assert recall_score(3, recent) > recall_score(2, very_old)


class TestStoreAndRecall:
    def _make_graph_and_settings(self) -> tuple[kglite.KnowledgeGraph, Settings]:
        g = kglite.KnowledgeGraph()
        s = Settings(packs_dir="/tmp/zekra_test_packs")
        return g, s

    def test_store_creates_entry(self):
        g, s = self._make_graph_and_settings()
        entry_id = store_observation(g, s, "keys_location", "on the counter")
        assert entry_id.startswith("me-")

        rows = g.cypher("MATCH (m:MemoryEntry) RETURN m.id, m.topic, m.content")
        assert len(rows) == 1

    def test_store_multiple_same_topic(self):
        g, s = self._make_graph_and_settings()
        store_observation(g, s, "keys_location", "on the counter")
        store_observation(g, s, "keys_location", "on the table")
        store_observation(g, s, "keys_location", "on the counter")

        rows = g.cypher("MATCH (m:MemoryEntry) RETURN m.id")
        assert len(rows) == 3  # each observation is its own node

    def test_recall_empty(self):
        g, _ = self._make_graph_and_settings()
        results = recall_topic(g, "keys")
        assert results == []

    def test_recall_single_entry(self):
        g, s = self._make_graph_and_settings()
        store_observation(g, s, "keys_location", "on the counter")
        results = recall_topic(g, "keys_location")
        assert len(results) == 1
        assert results[0].content == "on the counter"
        assert results[0].is_current
        assert results[0].count == 1

    def test_recall_frequency_ranking(self):
        g, s = self._make_graph_and_settings()
        # Counter 3x, table 1x
        store_observation(g, s, "keys_location", "on the counter")
        store_observation(g, s, "keys_location", "on the table")
        store_observation(g, s, "keys_location", "on the counter")
        store_observation(g, s, "keys_location", "on the counter")

        results = recall_topic(g, "keys_location")
        assert len(results) == 2
        # Most recent is "on the counter" (last stored) → current
        assert results[0].content == "on the counter"
        assert results[0].is_current
        assert results[0].count == 3
        # Table is the alternative
        assert results[1].content == "on the table"
        assert not results[1].is_current
        assert results[1].count == 1

    def test_recall_expired_event_filtered(self):
        g, s = self._make_graph_and_settings()
        # Store an expired event entry
        store_observation(
            g, s, "appointment", "dentist at 3pm",
            category=DecayCategory.EVENT,
            event_expires=dt.datetime.now() - dt.timedelta(days=1),
        )
        results = recall_topic(g, "appointment")
        assert results == []

    def test_recall_active_event_not_filtered(self):
        g, s = self._make_graph_and_settings()
        store_observation(
            g, s, "appointment", "dentist at 3pm",
            category=DecayCategory.EVENT,
            event_expires=dt.datetime.now() + dt.timedelta(days=1),
        )
        results = recall_topic(g, "appointment")
        assert len(results) == 1
