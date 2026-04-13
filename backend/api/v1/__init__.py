"""API v1 versioned router."""

from fastapi import APIRouter

from backend.api.v1.chat import router as chat_router
from backend.api.v1.events import router as events_router
from backend.api.v1.identify import router as identify_router
from backend.api.v1.ingest import router as ingest_router
from backend.api.v1.meds import router as meds_router
from backend.api.v1.memories import router as memories_router
from backend.api.v1.notes import router as notes_router
from backend.api.v1.people import router as people_router
from backend.api.v1.photos import router as photos_router
from backend.api.v1.relationships import router as relationships_router
from backend.api.v1.reminders import router as reminders_router

router = APIRouter(prefix="/api/v1")
router.include_router(chat_router)
router.include_router(events_router)
router.include_router(identify_router)
router.include_router(ingest_router)
router.include_router(meds_router)
router.include_router(memories_router)
router.include_router(notes_router)
router.include_router(people_router)
router.include_router(photos_router)
router.include_router(reminders_router)
router.include_router(relationships_router)
