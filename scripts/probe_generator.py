"""Programmatic probe generator for the SFT data-gen pipeline.

Walks an enriched pool entry from
[data/finetune/synthetic/enriched_pool.py](../data/finetune/synthetic/enriched_pool.py)
and emits probes that exercise every cascading-resolution path of the
`tell_me_about` dispatcher (name → relation → kinship → memory keyword →
none) plus a small set of pool-relevant probes for other tools.

Why pool-specific probes? `tell_me_about` is the only tool whose dispatcher
behavior depends on the seeded graph — direct name lookups, relation counts,
memory keywords all vary per pool. The other tools (today_summary, check_meds,
create_reminder, get_help, where_am_i, whos_with_me) return pool-agnostic
results, so they're already covered by the hand-written scenarios in
[macos_chat_harness.py](macos_chat_harness.py).

Output shape: each probe is a dict ready to be fed through the MLX teacher
harness, with `expected_step` carrying the dispatcher STEP we expect — used
by the harness to auto-flag scenarios where the dispatcher disagrees with
intent (graph inconsistency, regex bug, alias miss, etc).

Usage:
    from probe_generator import generate_probes
    from enriched_pool import ENRICHED
    probes = generate_probes(ENRICHED["Mary"])
    print(f"{len(probes)} probes for Mary")
"""

from __future__ import annotations

import dataclasses
import re
from typing import Iterable


@dataclasses.dataclass
class Probe:
    """One generated probe.

    `user_text` is the natural-language phrasing the patient would use.
    `expected_step` is what the `tell_me_about` dispatcher should return
    if the graph is seeded correctly — used by the harness to auto-flag
    mismatches. `probe_kind` tags which cascading path generated this probe
    (name / relation / kinship / keyword / none-match), so the SFT data
    can be stratified by path during training analysis.
    """
    user_text: str
    expected_step: str  # 'person' | 'person_multiple' | 'memory' | 'memory_multiple' | 'none'
    probe_kind: str     # 'name' | 'relation' | 'kinship' | 'keyword' | 'none' | 'no_tool'
    source: str         # which pool field generated this (e.g. "people[0].name", "memories[3].title")
    pool_entry_name: str
    expected_tool: str = "tell_me_about"  # 'tell_me_about' or 'no_tool' for negatives


# ─── Relation normalization (mirrors demo_seed.dart::_normalizePoolRelation) ─

# Pool relation strings → canonical RelationRole (only those that get an edge
# written to ObjectBox). Stays in lockstep with the Dart side; if Dart skips
# the edge, the Python side must skip the relation probe — otherwise
# `tell_me_about("my X")` returns STEP=none and we'd auto-flag a real bug.
_POOL_RELATION_TO_CANONICAL: dict[str, str] = {
    "spouse": "spouse",
    "child": "child",
    "parent": "parent",
    "sibling": "sibling",
    "best_friend": "friend",
    "lifelong_friend": "friend",
    "friend": "friend",
    "neighbor": "neighbor",
    "doctor": "doctor",
    "specialist": "doctor",
    "cardiologist": "doctor",
    "neurologist": "doctor",
    "caregiver": "caregiver",
    "home_aide": "caregiver",
    "helper": "caregiver",
    "nurse": "caregiver",
    "aide": "caregiver",
    # Intentionally absent (no kinship edge written, so no relation probe):
    # grandchild, child-in-law, community, church
}


# Proper-noun kinship aliases — only those a patient naturally says without
# possessive ("Tell me about Mom" works; "Tell me about Husband" doesn't —
# that case is already covered by the relation probe "tell me about my husband").
# Mirrors the proper-noun branches of RelationRole.fromAlias in
# [flutter/lib/models/relation_types.dart](../flutter/lib/models/relation_types.dart).
_KINSHIP_ALIASES: dict[str, str] = {
    "Mom": "parent",
    "Dad": "parent",
    "Mama": "parent",
    "Papa": "parent",
    "Mother": "parent",
    "Father": "parent",
}


# Phrasing pools per probe kind. Probes cycle through these so the SFT data
# captures intent stability across surface variation, not just "Tell me about
# X" repeated 30 times.
_NAME_PHRASINGS = [
    "Tell me about {x}.",
    "Who is {x}?",
    "What can you tell me about {x}?",
    "Remind me about {x}.",
    "I'd like to think about {x} for a minute.",
]

_RELATION_PHRASINGS_SINGULAR = [
    "Tell me about my {x}.",
    "What about my {x}?",
    "Who's my {x} again?",
]

_RELATION_PHRASINGS_PLURAL = [
    "Tell me about my {x}.",
    "What about my {x}?",
    "Who are my {x}?",
]

_KINSHIP_PHRASINGS = [
    "Tell me about {x}.",
    "What about {x}?",
    "Tell me what you remember about {x}.",
]

_KEYWORD_PHRASINGS = [
    "Tell me about {x}.",
    "I was just thinking about {x}.",
    "What do we know about {x}?",
    "Refresh my memory about {x}.",
]

_NONE_PHRASINGS = [
    "Tell me about {x}.",
    "What about {x}?",
    "Who is {x}?",
]


def _phrasing(pool: list[str], slot_index: int, value: str) -> str:
    """Round-robin phrasing selection. Same slot_index always yields the
    same phrasing (deterministic / reproducible). Probes for different
    slots cycle through variants."""
    return pool[slot_index % len(pool)].format(x=value)


# Friendly user-facing label per canonical role for "tell me about my <X>" probes.
_RELATION_LABEL: dict[str, str] = {
    "spouse": "spouse",
    "child": "children",  # plural — patient phrasing "tell me about my children"
    "parent": "parents",
    "sibling": "siblings",
    "friend": "friends",
    "neighbor": "neighbor",
    "doctor": "doctor",
    "caregiver": "caregiver",
}


# Memory-keyword stop list. Keywords shorter than 5 chars are dropped at
# extraction; this catches the longer non-distinctive ones (years, common
# words) that survive that filter.
_STOPWORDS = {
    "first", "second", "third", "before", "after", "around", "thirty",
    "forty", "fifty", "sixty", "seventy", "morning", "afternoon",
    "evening", "night", "summer", "winter", "spring", "autumn",
    "every", "always", "lasted", "still", "since", "again", "another",
    "together", "afterwards",
}


# ─── Probe builders, one per cascading path ──────────────────────────────────


def _name_probes(pool_entry: dict) -> Iterable[Probe]:
    """Direct name lookup — STEP=person. Cycles through several phrasings
    so the SFT data sees varied surface forms of the same intent."""
    name = pool_entry["name"]
    for i, person in enumerate(pool_entry["people"]):
        person_name = person["name"]
        # Each person gets one phrasing; cycle through the pool by index so
        # different people get different phrasings, and the same person always
        # gets the same one (reproducibility).
        yield Probe(
            user_text=_phrasing(_NAME_PHRASINGS, i, person_name),
            expected_step="person",
            probe_kind="name",
            source=f"people[{i}].name",
            pool_entry_name=name,
        )
        # Second phrasing for the same person — offset so it differs from the first.
        yield Probe(
            user_text=_phrasing(_NAME_PHRASINGS, i + 2, person_name),
            expected_step="person",
            probe_kind="name",
            source=f"people[{i}].name",
            pool_entry_name=name,
        )


def _relation_probes(pool_entry: dict) -> Iterable[Probe]:
    """Relation lookups — STEP=person if exactly one match, person_multiple
    otherwise. Skip relations that don't write a kinship edge (grandchild,
    child-in-law, community)."""
    name = pool_entry["name"]

    # Count canonical relations across the people list.
    by_canonical: dict[str, int] = {}
    for person in pool_entry["people"]:
        canonical = _POOL_RELATION_TO_CANONICAL.get(person["relation"])
        if canonical:
            by_canonical[canonical] = by_canonical.get(canonical, 0) + 1

    for i, (canonical, count) in enumerate(by_canonical.items()):
        # Pick the right label form: singular phrasings work better for
        # single-match relations ("my spouse"), plural for multi-match
        # ("my children", "my friends").
        if count == 1:
            label_singular = {
                "spouse": "spouse",
                "child": "child",
                "parent": "parent",
                "sibling": "sibling",
                "friend": "friend",
                "neighbor": "neighbor",
                "doctor": "doctor",
                "caregiver": "caregiver",
            }[canonical]
            user_text = _phrasing(_RELATION_PHRASINGS_SINGULAR, i, label_singular)
        else:
            label = _RELATION_LABEL[canonical]
            user_text = _phrasing(_RELATION_PHRASINGS_PLURAL, i, label)
        expected = "person" if count == 1 else "person_multiple"
        yield Probe(
            user_text=user_text,
            expected_step=expected,
            probe_kind="relation",
            source=f"relation:{canonical}({count})",
            pool_entry_name=name,
        )


def _kinship_probes(pool_entry: dict) -> Iterable[Probe]:
    """Kinship-alias resolution — only generate when the underlying relation
    is in the pool. Multiple aliases for the same relation give surface form
    variety but each yields the same expected_step."""
    name = pool_entry["name"]

    relations_present = {
        _POOL_RELATION_TO_CANONICAL.get(p["relation"])
        for p in pool_entry["people"]
        if _POOL_RELATION_TO_CANONICAL.get(p["relation"])
    }

    counts: dict[str, int] = {}
    for person in pool_entry["people"]:
        canonical = _POOL_RELATION_TO_CANONICAL.get(person["relation"])
        if canonical:
            counts[canonical] = counts.get(canonical, 0) + 1

    for i, (alias, canonical) in enumerate(_KINSHIP_ALIASES.items()):
        if canonical not in relations_present:
            continue
        count = counts.get(canonical, 0)
        expected = "person" if count == 1 else "person_multiple"
        yield Probe(
            user_text=_phrasing(_KINSHIP_PHRASINGS, i, alias),
            expected_step=expected,
            probe_kind="kinship",
            source=f"kinship:{alias}->{canonical}",
            pool_entry_name=name,
        )


def _keyword_probes(pool_entry: dict) -> Iterable[Probe]:
    """Memory keyword search — STEP=memory if exactly one title contains the
    keyword (case-insensitive substring), memory_multiple otherwise.

    Keywords are extracted from memory titles: capitalised tokens (Christmas,
    Beirut, Wedding) plus a small lowercase whitelist (wedding, anniversary).
    Stopwords filter out non-distinctive matches."""
    name = pool_entry["name"]
    titles = [m["title"] for m in pool_entry["memories"]]
    # Filter person names out of keyword candidates — the dispatcher cascades
    # name → relation → kinship → keyword, so "Sarah" always resolves via the
    # name path. A keyword probe for "Sarah" would auto-flag against the
    # dispatcher's actual STEP=person reply for no real reason.
    person_names_lower = {p["name"].lower() for p in pool_entry["people"]}

    # Capitalised tokens of length >= 5 — proper nouns, place names, holidays,
    # languages we'd realistically want to query against.
    capitalised = re.compile(r"\b[A-Z][a-z]{4,}\b")

    # Lowercase whitelist — common keywords patients use that don't capitalise
    # cleanly. Match these case-insensitively in titles.
    lowercase_whitelist = ["wedding", "graduation", "funeral", "honeymoon"]

    seen: set[str] = set()
    keyword_index = 0
    for title in titles:
        for token in capitalised.findall(title):
            keyword = token.lower()
            if keyword in _STOPWORDS or keyword in seen or keyword in person_names_lower:
                continue
            seen.add(keyword)
            hits = sum(1 for t in titles if keyword in t.lower())
            if hits == 0:
                continue
            expected = "memory" if hits == 1 else "memory_multiple"
            yield Probe(
                user_text=_phrasing(_KEYWORD_PHRASINGS, keyword_index, token),
                expected_step=expected,
                probe_kind="keyword",
                source=f"keyword:{keyword}({hits})",
                pool_entry_name=name,
            )
            keyword_index += 1

    for keyword in lowercase_whitelist:
        if keyword in seen:
            continue
        hits = sum(1 for t in titles if keyword in t.lower())
        if hits == 0:
            continue
        seen.add(keyword)
        expected = "memory" if hits == 1 else "memory_multiple"
        # Lowercase whitelist words read more naturally with "the" prefix
        # and a slightly different phrasing pool.
        user_text = _phrasing(_KEYWORD_PHRASINGS, keyword_index, f"the {keyword}")
        yield Probe(
            user_text=user_text,
            expected_step=expected,
            probe_kind="keyword",
            source=f"keyword:{keyword}({hits})",
            pool_entry_name=name,
        )
        keyword_index += 1


def _none_probes(pool_entry: dict) -> Iterable[Probe]:
    """Hard-coded none-match probes — names/words guaranteed not to be in the
    pool. Tests that the dispatcher returns STEP=none cleanly and the model
    learns to hedge instead of inventing."""
    name = pool_entry["name"]
    for guaranteed_miss, source in [
        ("Bermuda", "none:place_unknown"),
        ("my pet hamster", "none:no_pet"),
        ("Roderick", "none:name_unseeded"),
    ]:
        yield Probe(
            user_text=f"Tell me about {guaranteed_miss}.",
            expected_step="none",
            probe_kind="none",
            source=source,
            pool_entry_name=name,
        )


def _negative_no_tool_probes(pool_entry: dict) -> Iterable[Probe]:
    """Negative examples — contains a name/relation but the right behavior
    is NOT to call any tool. Mirrors the JR* patterns in macos_chat_harness.py
    but generated against THIS pool's actual people, so the negative
    examples cover real names the model might be tempted to dispatch on.

    The harness must capture these as `expected_tool="no_tool"` so the
    teacher's response is graded against "did not call tell_me_about".
    """
    name = pool_entry["name"]

    # Pick 3 family members for sentimental negatives + future-action negatives.
    family_relations = {"spouse", "child", "parent", "sibling"}
    family_people = [
        p for p in pool_entry["people"]
        if p["relation"] in family_relations
        and not p.get("deceased")
    ][:3]

    for person in family_people:
        person_name = person["name"]
        yield Probe(
            user_text=f"{person_name} is so kind.",
            expected_step="(no tool)",
            probe_kind="no_tool",
            source=f"negative:affirmation:{person_name}",
            pool_entry_name=name,
            expected_tool="no_tool",
        )
        yield Probe(
            user_text=f"I'm going to call {person_name} later.",
            expected_step="(no tool)",
            probe_kind="no_tool",
            source=f"negative:future_action:{person_name}",
            pool_entry_name=name,
            expected_tool="no_tool",
        )


# ─── Top-level entry point ──────────────────────────────────────────────────


def generate_probes(pool_entry: dict) -> list[Probe]:
    """Walk the pool entry through every cascading path and return the
    full list of probes. Order: name → relation → kinship → keyword →
    none-match → negatives."""
    probes: list[Probe] = []
    probes.extend(_name_probes(pool_entry))
    probes.extend(_relation_probes(pool_entry))
    probes.extend(_kinship_probes(pool_entry))
    probes.extend(_keyword_probes(pool_entry))
    probes.extend(_none_probes(pool_entry))
    probes.extend(_negative_no_tool_probes(pool_entry))
    return probes


# ─── CLI for inspection ─────────────────────────────────────────────────────


if __name__ == "__main__":
    import json
    import sys
    from pathlib import Path

    pool_path = Path(__file__).parent.parent / "data" / "finetune" / "synthetic"
    sys.path.insert(0, str(pool_path))
    from enriched_pool import ENRICHED  # noqa: E402

    target = sys.argv[1] if len(sys.argv) > 1 else "Mary"
    if target not in ENRICHED:
        print(f"Unknown pool entry '{target}'. Options: {sorted(ENRICHED)}")
        sys.exit(1)

    # Inject the name (enriched dict is keyed by name, not stored as a field).
    pool_entry = {"name": target, **ENRICHED[target]}
    probes = generate_probes(pool_entry)
    print(f"\n[probe_generator] {len(probes)} probes for {target}\n")
    by_kind: dict[str, list[Probe]] = {}
    for probe in probes:
        by_kind.setdefault(probe.probe_kind, []).append(probe)
    for kind, group in sorted(by_kind.items()):
        print(f"── {kind} ({len(group)}) ──")
        for probe in group:
            print(f"  [{probe.expected_step:<17s}] {probe.user_text}")
        print()
