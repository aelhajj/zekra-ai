"""EXIF metadata extraction for ingested photos.

Isolated so the ``detect`` node in ``backend/pipelines/ingest.py`` can grab
capture dates without owning the parsing logic. Currently only
``date_taken`` is extracted — the ``propose_merges`` step in clustering
uses it as a temporal signal when suggesting cluster merges (two clusters
with non-overlapping date ranges ≥2 years apart get a bonus). GPS or
other fields can be added when a node actually needs them.
"""

import datetime as dt
from pathlib import Path
from typing import Any

from PIL import Image

from backend.logging import logger

# Pillow EXIF tag IDs. Kept as module constants rather than resolved from
# ``PIL.ExifTags.TAGS`` at call time because they're stable spec constants.
_EXIF_SUB_IFD = 0x8769  # Exif sub-IFD offset in the main IFD
_DATETIME_ORIGINAL = 36867  # DateTimeOriginal — actual capture time, not file mtime


def extract_metadata(image_path: str | Path) -> dict[str, Any]:
    """Return available EXIF metadata for an image.

    Returns a dict with only the fields that could be parsed. Missing or
    malformed fields are omitted rather than set to ``None``, so callers
    can use ``metadata.get("date_taken")`` with a sensible default.

    Only ``date_taken`` is populated today. Call sites should treat this
    as best-effort — no EXIF (e.g., screenshots, exported images) is not
    an error.
    """
    try:
        with Image.open(image_path) as image:
            exif = image.getexif()
            # DateTimeOriginal lives in the Exif sub-IFD, not the main IFD
            # where DateTime (306) would surface — that one is usually the
            # file modification timestamp, which is not what we want.
            exif_ifd = exif.get_ifd(_EXIF_SUB_IFD)
            raw_datetime = exif_ifd.get(_DATETIME_ORIGINAL)
    except (OSError, Image.UnidentifiedImageError) as e:
        logger.warning("Failed to read EXIF from %s: %s", image_path, e)
        return {}

    if not raw_datetime:
        return {}

    try:
        # EXIF datetime format is "YYYY:MM:DD HH:MM:SS" (per spec)
        parsed = dt.datetime.strptime(str(raw_datetime), "%Y:%m:%d %H:%M:%S").date()
    except (ValueError, TypeError):
        logger.warning("Unparseable EXIF DateTimeOriginal %r in %s", raw_datetime, image_path)
        return {}

    return {"date_taken": parsed}
