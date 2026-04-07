"""Medication endpoints: schedules, confirmation, pending doses."""

import datetime as dt
import json

from fastapi import APIRouter, Depends

from backend.api.dependencies import get_store
from backend.api.models import MedConfirm, MedScheduleCreate, PendingDose
from backend.graph.store import GraphStore
from backend.models.graph import MedLog, MedSchedule
from backend.utils import new_id

router = APIRouter(prefix="/meds", tags=["medications"])


@router.post("/schedules", status_code=201)
def create_schedule(
    body: MedScheduleCreate,
    store: GraphStore = Depends(get_store),
) -> MedSchedule:
    """Caregiver creates a medication schedule."""
    schedule = MedSchedule(id=new_id("ms"), **body.model_dump())
    store.create_node("MedSchedule", schedule)
    return schedule


@router.get("/schedules")
def list_schedules(store: GraphStore = Depends(get_store)) -> list[dict]:
    return store.query(
        "MATCH (s:MedSchedule) WHERE s.active = true "
        "RETURN s.id, s.medication, s.dosage, s.times, s.notes",
    )


@router.post("/confirm", status_code=201)
def confirm_dose(
    body: MedConfirm,
    store: GraphStore = Depends(get_store),
) -> MedLog:
    """Patient or caregiver confirms a dose was taken."""
    store.get_or_raise("MedSchedule", body.med_schedule_id)
    log = MedLog(
        id=new_id("ml"),
        med_schedule_id=body.med_schedule_id,
        confirmed_by=body.confirmed_by,
        notes=body.notes,
    )
    store.create_node("MedLog", log)
    store.connect("MED_LOG_FOR", "MedLog", log.id, "MedSchedule", body.med_schedule_id)
    return log


@router.get("/pending")
def pending_doses(store: GraphStore = Depends(get_store)) -> list[PendingDose]:
    """Get medication doses not yet confirmed today. Frontend polls this."""
    schedules = store.query(
        "MATCH (s:MedSchedule) WHERE s.active = true "
        "RETURN s.id, s.medication, s.dosage, s.times, s.notes",
    )
    if not schedules:
        return []

    today_start = dt.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    logs = store.query(
        "MATCH (l:MedLog) WHERE l.taken_at >= $today RETURN l.med_schedule_id",
        params={"today": today_start.isoformat()},
    )
    taken_ids = {str(log["med_schedule_id"]) for log in logs}

    pending = []
    for s in schedules:
        if s["id"] not in taken_ids:
            times = s.get("times", "[]")
            if isinstance(times, str):
                try:
                    times = json.loads(times)
                except (json.JSONDecodeError, TypeError):
                    times = [times]
            pending.append(
                PendingDose(
                    schedule_id=s["id"],
                    medication=s["medication"],
                    dosage=s["dosage"],
                    times=times,
                    notes=s.get("notes"),
                )
            )
    return pending
