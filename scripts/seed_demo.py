"""Seed a demo KG with a small family using FG-NET faces.

Only the MOST RECENT photo per subject goes into the KG (what a caregiver would upload).
All younger photos are held out for evaluation — testing cross-age identification.

FG-NET naming: {subject_id}A{age}.JPG (e.g. 001A05.JPG = subject 1, age 5)

Usage:
    uv run python scripts/seed_demo.py
"""

import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from backend.config import settings
from backend.graph import loader, schema
from backend.models.graph import Memory, Person, Photo
from backend.vision import FaceEmbedder

FGNET_DIR = Path("data/datasets/fgnet/FGNET/images")

# Map FG-NET subjects to our family. Pick subjects with wide age ranges.
FAMILY = {
    "p_ahmad": {
        "name": "Ahmad",
        "relationship": "grandson",
        "description": "Eldest grandson, 22. Studies engineering. Loves football.",
        "subject": "001",  # ages 2–43, 15 photos
    },
    "p_sarah": {
        "name": "Sarah",
        "relationship": "daughter",
        "description": "Fatima's daughter, 48. Works as a nurse. Visits every weekend.",
        "subject": "002",  # ages 3–38, 16 photos
    },
    "p_omar": {
        "name": "Omar",
        "relationship": "husband",
        "description": "Fatima's late husband. Was a carpenter. Passed away 2018.",
        "subject": "003",  # ages 18–61, 12 photos
    },
    "p_dr_hana": {
        "name": "Dr. Hana",
        "relationship": "doctor",
        "description": "Fatima's neurologist. Appointment every 3 months.",
        "subject": "010",  # ages 1–18, 12 photos
    },
    "p_neighbor": {
        "name": "Abu Khaled",
        "relationship": "neighbor",
        "description": "Next-door neighbor for 30 years. Brings fruit from his garden.",
        "subject": "020",  # ages 2–36, 13 photos
    },
}


def _age_to_era(age: int) -> str:
    if age <= 12:
        return "child"
    if age <= 19:
        return "teen"
    if age <= 30:
        return "young_adult"
    if age <= 50:
        return "adult"
    return "elderly"


def _parse_fgnet_filename(filename: str) -> tuple[str, int]:
    """Parse '001A05.JPG' → ('001', 5)."""
    stem = Path(filename).stem
    subject = stem[:3]
    age_str = stem[4:].rstrip("abcdefgh")
    return subject, int(age_str)


def _pick_profile_photo(paths: list[Path]) -> tuple[Path, int]:
    """Pick the most recent (highest age) photo that has a detectable face."""
    # Sort by age descending — pick the first one that has a detectable face
    parsed = [(p, _parse_fgnet_filename(p.name)[1]) for p in paths]
    parsed.sort(key=lambda x: x[1], reverse=True)
    return parsed[0]  # embedder will verify face detection


def main() -> None:
    from kglite import KnowledgeGraph

    if not FGNET_DIR.exists():
        print(f"FG-NET not found at {FGNET_DIR}")
        print(
            "Run: KAGGLE_API_TOKEN=$(cat ~/.kaggle/tokens/default.token) kaggle datasets download -d aiolapo/fgnet-dataset -p data/datasets/fgnet --unzip"
        )
        return

    kg = KnowledgeGraph()
    embedder = FaceEmbedder()

    # --- People ---
    people = [
        Person(
            id=pid,
            name=info["name"],
            relationship=info["relationship"],
            description=info["description"],
        )
        for pid, info in FAMILY.items()
    ]
    people.append(
        Person(
            id="p_grandma",
            name="Fatima",
            relationship="patient",
            description="The patient. Retired schoolteacher, loves gardening and cooking.",
        )
    )
    loader.add_nodes(kg, people, schema.PERSON)

    # --- Memories ---
    memories = [
        Memory(
            id="m_park",
            title="Friday park visits with Ahmad",
            description="Every Friday after school, Fatima would take Ahmad to the park. He would play football while she sat under the olive tree.",
            people_ids=["p_grandma", "p_ahmad"],
        ),
        Memory(
            id="m_cooking",
            title="Teaching Sarah to cook maqlouba",
            description="Fatima taught Sarah her famous maqlouba recipe when Sarah was 15. They still cook it together on Eid.",
            people_ids=["p_grandma", "p_sarah"],
        ),
        Memory(
            id="m_wedding",
            title="Fatima and Omar's wedding",
            description="Married in 1975 in the village. Omar built their house with his own hands.",
            people_ids=["p_grandma", "p_omar"],
        ),
        Memory(
            id="m_graduation",
            title="Ahmad's high school graduation",
            description="Ahmad graduated top of his class. Fatima cried with pride and gave him Omar's watch.",
            people_ids=["p_grandma", "p_ahmad"],
        ),
    ]
    loader.add_nodes(kg, memories, schema.MEMORY, drop_fields=["people_ids"])
    for mem in memories:
        for pid in mem.people_ids:
            loader.add_connections(kg, [(pid, mem.id)], schema.HAS_MEMORY)
            loader.add_connections(kg, [(mem.id, pid)], schema.SHARED_MEMORY)

    # --- Profile photos: only the MOST RECENT embeddable photo per person ---
    all_embeddings: dict[str, list[float]] = {}

    for person_id, info in FAMILY.items():
        subject = info["subject"]
        paths = sorted(FGNET_DIR.glob(f"{subject}A*.JPG"))
        parsed = [(p, _parse_fgnet_filename(p.name)[1]) for p in paths]
        parsed.sort(key=lambda x: x[1], reverse=True)

        # Find the most recent photo with a detectable face
        for path, age in parsed:
            vec = embedder.embed(str(path))
            if vec is not None:
                photo_id = f"ph_{subject}_{age:02d}"
                photo = Photo(
                    id=photo_id,
                    person_id=person_id,
                    file_path=str(path),
                    label=f"{info['name']} at age {age}",
                    age_era=_age_to_era(age),
                )
                loader.add_nodes(
                    kg,
                    [photo],
                    schema.PHOTO,
                    drop_fields=["person_id"],
                    extra_columns={"face": "face"},
                )
                loader.add_connections(kg, [(person_id, photo_id)], schema.HAS_PHOTO)
                all_embeddings[photo_id] = vec
                print(f"  Profile: {info['name']} → {path.name} (age {age})")
                break
        else:
            print(f"  WARNING: No embeddable photo for {info['name']}")

    if all_embeddings:
        kg.set_embeddings("Photo", "face", all_embeddings)

    # --- Save ---
    pack_path = settings.packs_dir / "zekra.kgl"
    settings.packs_dir.mkdir(parents=True, exist_ok=True)
    kg.save(str(pack_path))

    print(f"\nSeed KG saved to {pack_path}")
    print(f"People: {len(people)}, Profile photos: {len(all_embeddings)}")
    print("Remaining FG-NET photos are held out for evaluation.")


if __name__ == "__main__":
    main()
