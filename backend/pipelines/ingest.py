"""Photo ingest pipeline — LangGraph DAG for batch photo processing.

Flow:
    photos → detect/embed → search KG → Gemma verifies uncertain
        → PAUSE for caregiver review (single interrupt, full report)
        → caregiver approves/corrects/names new people
        → persist to KG

Not agentic — deterministic pipeline with one LLM step and one human-in-the-loop.
Caregiver triggers this when bulk-uploading family photos.

Usage:
    pipeline = create_ingest_pipeline(kg, embedder, llm_client)

    # Phase 1: run up to the interrupt
    state = pipeline.invoke({"photos": [{"path": "...", "label": "..."}]})

    # State now contains the full report for caregiver review:
    #   matched  — auto-assigned (high confidence)
    #   verified — Gemma-verified (caregiver can override)
    #   rejected — Gemma-rejected (caregiver assigns manually)
    #   unmatched — no match (caregiver names new people)

    # Phase 2: caregiver reviews, then resume with corrections
    pipeline.invoke(state, config={"corrections": [...]})
"""

from pathlib import Path
from typing import TypedDict

from kglite import KnowledgeGraph
from langchain_core.messages import HumanMessage
from langgraph.graph import StateGraph
from langgraph.graph.state import CompiledStateGraph

from backend.config import Settings
from backend.graph import loader, schema
from backend.graph.queries import save_pack
from backend.llm.client import LLMClient
from backend.logging import logger
from backend.models.graph import Photo
from backend.vision import FaceEmbedder
from backend.vision.search import (
    CONFIDENCE_HIGH,
    FaceCandidate,
    get_candidate_context,
    search_by_vector,
)

# --- State ---


class IngestState(TypedDict, total=False):
    """State for the ingest pipeline."""

    # Input
    photos: list[dict]  # [{path, label, age_era, person_id?}]

    # After embed
    embedded: list[dict]  # [{path, photo_id, embedding, label, age_era, person_id?}]

    # After match + verify (presented to caregiver for review)
    matched: list[dict]  # high confidence — auto-assigned
    verified: list[dict]  # Gemma-verified from uncertain
    rejected: list[dict]  # Gemma-rejected from uncertain
    unmatched: list[dict]  # no match — new person

    # After caregiver review (caregiver corrects, then pipeline resumes)
    approved: list[dict]  # final list to persist [{photo_id, person_id, embedding, ...}]


# --- Build the pipeline ---


def create_ingest_pipeline(
    kg: KnowledgeGraph,
    embedder: FaceEmbedder,
    llm_client: LLMClient,
    app_settings: Settings,
) -> "CompiledStateGraph":
    """Create the photo ingest LangGraph DAG with human-in-the-loop.

    Dependencies are injected — node functions close over them.
    The pipeline pauses after verify for caregiver review.
    """

    def embed_photos(state: IngestState) -> dict:
        """Detect faces and generate embeddings for each photo."""
        embedded = []
        for photo in state["photos"]:
            path = photo["path"]
            vec = embedder.embed(path)
            if vec is None:
                logger.warning("No face detected in %s, skipping", path)
                continue
            embedded.append(
                {
                    **photo,
                    "embedding": vec,
                    "photo_id": f"ph_{Path(path).stem}",
                }
            )
        logger.info("Embedded %d/%d photos", len(embedded), len(state["photos"]))
        return {"embedded": embedded}

    def match_faces(state: IngestState) -> dict:
        """Search KG for existing face matches, sort by confidence tier."""
        matched, uncertain, unmatched = [], [], []

        for item in state["embedded"]:
            if item.get("person_id"):
                matched.append({**item, "score": 1.0, "source": "caregiver"})
                continue

            vec = embedder.embed(item["path"])
            if vec is None:
                continue

            candidates = search_by_vector(kg, vec)
            if not candidates:
                unmatched.append(item)
            elif candidates[0].score >= CONFIDENCE_HIGH:
                matched.append(
                    {
                        **item,
                        "person_id": candidates[0].person_id,
                        "person_name": candidates[0].person_name,
                        "score": candidates[0].score,
                        "source": "auto",
                    }
                )
            else:
                uncertain.append(
                    {
                        **item,
                        "candidates": [
                            {
                                "person_id": c.person_id,
                                "person_name": c.person_name,
                                "score": c.score,
                            }
                            for c in candidates
                        ],
                    }
                )

        logger.info(
            "Match results: %d auto-assigned, %d uncertain, %d unmatched",
            len(matched),
            len(uncertain),
            len(unmatched),
        )
        return {"matched": matched, "uncertain": uncertain, "unmatched": unmatched}

    def verify_uncertain(state: IngestState) -> dict:
        """Use Gemma to verify uncertain matches."""
        uncertain = state.get("uncertain", [])
        if not uncertain:
            return {"verified": [], "rejected": []}

        verified, rejected = [], []

        for item in uncertain:
            top = item["candidates"][0]

            candidate = FaceCandidate(
                person_id=top["person_id"],
                person_name=top["person_name"],
                photo_id="",
                score=top["score"],
            )
            contexts = get_candidate_context(kg, [candidate])
            context_str = (
                contexts[0].to_prompt_str()
                if contexts
                else f"{top['person_name']} (score: {top['score']:.2f})"
            )

            prompt = (
                f"You are verifying a face match for a memory care app.\n\n"
                f"A new photo was uploaded: '{item.get('label', 'unknown')}'\n"
                f"The face matching system found a possible match:\n{context_str}\n\n"
                f"Based on the confidence score and context, is this likely the same person?\n"
                f"Consider that cross-age face matching (e.g., child → adult) often has lower scores.\n"
                f"A score of 0.4-0.5 across 20+ years of age difference is reasonable.\n\n"
                f"Reply with ONLY 'yes' or 'no'."
            )

            response = llm_client.chat([HumanMessage(content=prompt)])
            answer = response.content.strip().lower() if response.content else "no"

            if "yes" in answer:
                verified.append(
                    {
                        **item,
                        "person_id": top["person_id"],
                        "person_name": top["person_name"],
                        "score": top["score"],
                        "source": "gemma_verified",
                    }
                )
                logger.info("Gemma verified: %s → %s", item.get("label"), top["person_name"])
            else:
                rejected.append(item)
                logger.info("Gemma rejected: %s ≠ %s", item.get("label"), top["person_name"])

        return {"verified": verified, "rejected": rejected}

    def persist_approved(state: IngestState) -> dict:
        """Write approved photos to the KG. Runs after caregiver review."""
        approved = state.get("approved", [])
        if not approved:
            logger.info("Nothing to persist — no approved photos")
            return {}

        embeddings_to_store: dict[str, list[float]] = {}

        for item in approved:
            photo_id = item["photo_id"]
            person_id = item["person_id"]

            photo = Photo(
                id=photo_id,
                person_id=person_id,
                file_path=item["path"],
                label=item.get("label", ""),
                age_era=item.get("age_era"),
            )
            loader.add_nodes(
                kg, [photo], schema.PHOTO, drop_fields=["person_id"], extra_columns={"face": "face"}
            )
            loader.add_connections(kg, [(person_id, photo_id)], schema.HAS_PHOTO)

            if "embedding" in item:
                embeddings_to_store[photo_id] = item["embedding"]

        if embeddings_to_store:
            kg.set_embeddings("Photo", "face", embeddings_to_store)

        save_pack(kg, app_settings)
        logger.info("Persisted %d photos to KG", len(approved))
        return {}

    # --- Assemble graph ---

    builder = StateGraph(IngestState)  # type: ignore

    builder.add_node("embed", embed_photos)
    builder.add_node("match", match_faces)
    builder.add_node("verify", verify_uncertain)
    builder.add_node("persist", persist_approved)

    builder.set_entry_point("embed")
    builder.add_edge("embed", "match")
    builder.add_edge("match", "verify")
    builder.add_edge("verify", "persist")
    builder.add_edge("persist", "__end__")

    return builder.compile(interrupt_before=["persist"])
