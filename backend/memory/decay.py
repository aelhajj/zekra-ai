"""Passive decay logic for memory entries.

Freshness is evaluated at query time — nothing is deleted.
"""

import datetime as dt

from backend.models.graph import DecayCategory, FreshnessTier

# Thresholds per category: (fresh_limit, hedge_limit)
# Below fresh_limit → FRESH, below hedge_limit → HEDGE, else → STALE
_THRESHOLDS: dict[DecayCategory, tuple[dt.timedelta, dt.timedelta]] = {
    DecayCategory.VOLATILE: (dt.timedelta(hours=6), dt.timedelta(hours=24)),
    DecayCategory.SLOW_DECAY: (dt.timedelta(days=2), dt.timedelta(days=7)),
}


def freshness_tier(observed_at: dt.datetime, category: DecayCategory) -> FreshnessTier:
    """Determine how confidently the agent should present a memory entry."""
    if category in (DecayCategory.PERMANENT, DecayCategory.EVENT):
        return FreshnessTier.FRESH

    fresh_limit, hedge_limit = _THRESHOLDS[category]
    age = dt.datetime.now() - observed_at
    if age < fresh_limit:
        return FreshnessTier.FRESH
    if age < hedge_limit:
        return FreshnessTier.HEDGE
    return FreshnessTier.STALE


def recall_score(count: int, last_observed: dt.datetime) -> float:
    """Frequency-weighted recency score for ranking alternatives.

    score = count * recency_factor
    Recency decays over days: 1.0 at t=0, ~0.5 at 24h, ~0.33 at 48h.
    """
    age_hours = max((dt.datetime.now() - last_observed).total_seconds() / 3600, 0)
    recency = 1.0 / (1.0 + age_hours / 24.0)
    return count * recency
