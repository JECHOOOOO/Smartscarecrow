"""Publish a compact, atomic result feed for the Flutter mobile app."""

from __future__ import annotations

import io
import json
import os
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from PIL import Image

from services.image_service import ValidatedImage


class LivePublishError(RuntimeError):
    """Raised when a validated result cannot be published locally."""


def publish_live_result(
    live_directory: str | Path,
    *,
    image: ValidatedImage,
    analysis: dict[str, Any],
    zone: str,
    camera_angle: int,
    device_id: str,
) -> dict[str, Any]:
    live_root = Path(live_directory).resolve()
    image_directory = live_root / "images"
    analysis_id = uuid.uuid4().hex
    image_name = f"{analysis_id}.jpg"
    image_path = image_directory / image_name

    try:
        image_directory.mkdir(parents=True, exist_ok=True, mode=0o755)
        preview_data = _make_preview(image.data)
        temporary_image = image_path.with_suffix(".jpg.tmp")
        temporary_image.write_bytes(preview_data)
        os.chmod(temporary_image, 0o644)
        temporary_image.replace(image_path)

        payload = {
            "schema_version": 1,
            "analysis_id": analysis_id,
            "device_id": device_id,
            "zone": zone,
            "camera_angle": camera_angle,
            "is_rice_field": analysis["is_rice_field"],
            "classification": analysis["classification"],
            "confidence": analysis["confidence"],
            "reason": analysis["reason"],
            "visible_evidence": analysis["visible_evidence"],
            "image_path": f"images/{image_name}",
            "image_mime_type": "image/jpeg",
            "analyzed_at": datetime.now(timezone.utc).isoformat(),
            "source": "Raspberry Pi · Gemini Vision",
            "status": "completed",
        }
        # Durable queue is outside the HTTP-served directory; the cloud worker
        # uploads it without repeating the Gemini request.
        from services.cloud_sync import atomic_json
        (live_root.parent / 'cloud_queue').mkdir(parents=True, exist_ok=True, mode=0o700)
        atomic_json(live_root.parent / 'cloud_queue' / f'{analysis_id}.json', payload)
        temporary_json = live_root / "latest.json.tmp"
        temporary_json.write_text(
            json.dumps(payload, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        os.chmod(temporary_json, 0o644)
        temporary_json.replace(live_root / "latest.json")
        # Retain images referenced by permanent history; disk usage must be monitored.
        return payload
    except (OSError, ValueError, KeyError) as exc:
        raise LivePublishError(
            "Live mobile result could not be published locally."
        ) from exc


def _make_preview(data: bytes) -> bytes:
    with Image.open(io.BytesIO(data)) as decoded:
        decoded.load()
        decoded.thumbnail((1280, 1280), Image.Resampling.LANCZOS)
        if decoded.mode != "RGB":
            decoded = decoded.convert("RGB")
        output = io.BytesIO()
        decoded.save(output, format="JPEG", quality=82, optimize=True)
        return output.getvalue()


def _remove_old_images(image_directory: Path, *, keep: int) -> None:
    images = sorted(
        image_directory.glob("*.jpg"),
        key=lambda path: path.stat().st_mtime,
        reverse=True,
    )
    for old_image in images[keep:]:
        old_image.unlink(missing_ok=True)
