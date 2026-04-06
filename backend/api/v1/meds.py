"""Medication endpoints: schedules, confirmation, pending doses."""

import datetime as dt
import json

import pandas as pd
from fastapi import APIRouter, Depends
from kglite import KnowledgeGraph

from backend.api.dependencies import get_kg, get_settings
from backend.api.errors import get_or_404
from backend.api.models import MedConfirm, MedScheduleCreate, PendingDose
from backend.config import Settings
from backend.graph.queries import cypher_dicts, save_pack
from backend.models.graph import MedLog, MedSchedule
from backend.utils import new_id

router = APIRouter(prefix="/meds", tags=["medications"])


@router.post("/schedules", status_code=201)
def create_schedule(
    body: MedScheduleCreate,
    kg: KnowledgeGraph = Depends(get_kg),
    settings: Settings = Depends(get_settings),
) -> MedSchedule:
    """Caregiver creates a medication schedule."""
    schedule = MedSchedule(id=new_id("ms"), **body.model_dump())
    data = schedule.model_dump()
    data["times"] = json.dumps(data["times"])  # KGLite stores flat values
    df = pd.DataFrame([data])
    kg.add_nodes(df, "MedSchedule", "id", node_title_field="medication", conflict_handling="skip")
    save_pack(kg, settings)
    return schedule


@router.get("/schedules")
def list_schedules(kg: KnowledgeGraph = Depends(get_kg)) -> list[dict]:
    return cypher_dicts(
        kg,
        "MATCH (s:MedSchedule) WHERE s.active = true "
        "RETURN s.id, s.medication, s.dosage, s.times, s.notes",
    )


@router.post("/confirm", status_code=201)
def confirm_dose(
    body: MedConfirm,
    kg: KnowledgeGraph = Depends(get_kg),
    settings: Settings = Depends(get_settings),
) -> MedLog:
    """Patient or caregiver confirms a dose was taken."""
    get_or_404(kg, "MedSchedule", body.med_schedule_id)
    log = MedLog(
        id=new_id("ml"),
        med_schedule_id=body.med_schedule_id,
        confirmed_by=body.confirmed_by,
        notes=body.notes,
    )
    data = log.model_dump()
    data["taken_at"] = data["taken_at"].isoformat()
    df = pd.DataFrame([data])
    kg.add_nodes(df, "MedLog", "id", node_title_field="med_schedule_id", conflict_handling="skip")

    # Link log to schedule
    conn_df = pd.DataFrame([{"source": log.id, "target": body.med_schedule_id}])
    kg.add_connections(conn_df, "MED_LOG_FOR", "MedLog", "source", "MedSchedule", "target")
    save_pack(kg, settings)
    return log


@router.get("/pending")
def pending_doses(kg: KnowledgeGraph = Depends(get_kg)) -> list[PendingDose]:
    """Get medication doses not yet confirmed today. Frontend polls this."""
    schedules = cypher_dicts(
        kg,
        "MATCH (s:MedSchedule) WHERE s.active = true "
        "RETURN s.id, s.medication, s.dosage, s.times, s.notes",
    )
    if not schedules:
        return []

    today_start = dt.datetime.now().replace(hour=0, minute=0, second=0, microsecond=0)
    logs = cypher_dicts(
        kg,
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
            pending.append(PendingDose(
                schedule_id=s["id"],
                medication=s["medication"],
                dosage=s["dosage"],
                times=times,
                notes=s.get("notes"),
            ))
    return pending
