"""SqliteSaver factory for LangGraph runs.

One file-backed saver lives at ``CHECKPOINT_DB_PATH`` and is shared across all
compiled graphs in the process. Each ``POST /ingest`` run is one LangGraph
thread; its state is checkpointed between nodes so a caregiver can walk away
mid-review and resume later via ``POST /ingest`` with ``{thread_id, resume_with}``.

This module is deliberately thin: it only knows about the checkpointer. The
``ingest_sessions`` table that tracks active/done/failed runs lives in
``backend/pipelines/sessions.py`` — it shares the same sqlite file via the
exported ``CHECKPOINT_DB_PATH`` constant but opens its own connection.
"""

import sqlite3
from functools import lru_cache
from pathlib import Path

from langgraph.checkpoint.sqlite import SqliteSaver

from backend.logging import logger

CHECKPOINT_DB_PATH = Path("packs") / "checkpoints.sqlite"


@lru_cache(maxsize=1)
def get_checkpointer() -> SqliteSaver:
    """Return the process-wide SqliteSaver, creating the backing file on first call.

    ``check_same_thread=False`` because FastAPI workers may dispatch across
    threads while the saver is shared. ``lru_cache`` gives us a module-scoped
    singleton so the compiled ingest graph can hold a long-lived reference.
    """
    CHECKPOINT_DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(str(CHECKPOINT_DB_PATH), check_same_thread=False)
    saver = SqliteSaver(connection)
    saver.setup()
    logger.info("SqliteSaver ready at %s", CHECKPOINT_DB_PATH)
    return saver
