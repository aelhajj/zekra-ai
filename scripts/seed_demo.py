"""Seed a demo KG with a small family using FG-NET faces.

Only the MOST RECENT photo per subject goes into the KG (what a caregiver would upload).
All younger photos are held out for evaluation — testing cross-age identification.

Schema: Photo --HAS_FACE--> FaceDetection --OF_PERSON--> Person
(the old HAS_PHOTO relationship is gone; Person ← FaceDetection is the link now)

FG-NET naming: {subject_id}A{age}.JPG (e.g. 001A05.JPG = subject 1, age 5)

Usage:
    uv run python scripts/seed_demo.py
"""

import shutil
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import kuzu

from backend.config import settings
from backend.graph.schema import init_schema
from backend.graph.store import GraphStore
from backend.models.graph import FaceDetection, Memory, Person, Photo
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


def _parse_fgnet_filename(filename: str) -> tuple[str, int]:
    """Parse '001A05.JPG' → ('001', 5)."""
    stem = Path(filename).stem
    subject = stem[:3]
    age_str = stem[4:].rstrip("abcdefgh")
    return subject, int(age_str)


def main() -> None:
    if not FGNET_DIR.exists():
        print(f"FG-NET not found at {FGNET_DIR}")
        print(
            "Run: KAGGLE_API_TOKEN=$(cat ~/.kaggle/tokens/default.token) "
            "kaggle datasets download -d aiolapo/fgnet-dataset -p data/datasets/fgnet --unzip"
        )
        return

    # Fresh DB
    db_path = settings.packs_dir / "zekra.kuzu"
    if db_path.exists():
        if db_path.is_dir():
            shutil.rmtree(db_path)
        else:
            db_path.unlink()  # stale file from KGLite era
    settings.packs_dir.mkdir(parents=True, exist_ok=True)
    db = kuzu.Database(str(db_path))
    conn = kuzu.Connection(db)
    init_schema(conn)
    store = GraphStore(conn)
    embedder = FaceEmbedder()

    thumbnails_dir = settings.thumbnails_dir
    thumbnails_dir.mkdir(parents=True, exist_ok=True)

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
    store.add_nodes("Person", people)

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
    store.add_nodes("Memory", memories, drop_fields=["people_ids"])
    for mem in memories:
        for pid in mem.people_ids:
            store.connect("HAS_MEMORY", "Person", pid, "Memory", mem.id)
            store.connect("SHARED_MEMORY", "Memory", mem.id, "Person", pid)

    # --- Profile photos: most recent embeddable photo per person ---
    # Schema: Photo --HAS_FACE--> FaceDetection --OF_PERSON--> Person
    photo_count = 0

    for person_id, info in FAMILY.items():
        subject = info["subject"]
        paths = sorted(FGNET_DIR.glob(f"{subject}A*.JPG"))
        parsed = [(p, _parse_fgnet_filename(p.name)[1]) for p in paths]
        parsed.sort(key=lambda x: x[1], reverse=True)

        # Find the most recent photo with a detectable face
        for path, age in parsed:
            detected = embedder.detect_all(
                image_path=str(path),
                photo_id=f"ph_{subject}_{age:02d}",
                thumbnail_dir=thumbnails_dir,
            )
            if not detected:
                continue

            # Use the largest/best face (first in the list, sorted by score)
            face = detected[0]
            photo_id = f"ph_{subject}_{age:02d}"

            # Create Photo node
            photo = Photo(
                id=photo_id,
                file_path=str(path),
                label=f"{info['name']} at age {age}",
            )
            store.create_node("Photo", photo)

            # Create FaceDetection node with embedding
            face_model = FaceDetection(
                id=face.face_id,
                photo_id=face.photo_id,
                detection_score=face.detection_score,
                thumbnail_path=face.thumbnail_path,
            )
            store.create_node(
                "FaceDetection",
                face_model,
                drop_fields=["photo_id"],
                extra={
                    "embedding": face.embedding,
                    "bounding_box": face.bounding_box,
                },
            )

            # Wire relationships
            store.connect("HAS_FACE", "Photo", photo_id, "FaceDetection", face.face_id)
            store.connect("OF_PERSON", "FaceDetection", face.face_id, "Person", person_id)

            photo_count += 1
            print(f"  Profile: {info['name']} → {path.name} (age {age})")
            break
        else:
            print(f"  WARNING: No embeddable photo for {info['name']}")

    print(f"\nSeed KG saved to {db_path}")
    print(f"People: {len(people)}, Profile photos: {photo_count}")
    print("Remaining FG-NET photos are held out for evaluation.")


if __name__ == "__main__":
    main()
