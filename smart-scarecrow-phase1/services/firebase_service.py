"""Local image storage, Cloud Firestore, and safe retry support."""

from __future__ import annotations

import json
import hashlib
import os
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

import firebase_admin
from firebase_admin import credentials, firestore

from config import Settings
from services.image_service import ValidatedImage


class FirebaseError(RuntimeError):
    """Base class for controlled Firebase failures."""


class FirebaseConfigurationError(FirebaseError):
    pass


class FirebaseAuthenticationError(FirebaseError):
    pass


class LocalImageStorageError(FirebaseError):
    pass


class FirestoreWriteError(FirebaseError):
    def __init__(self, message: str, *, image_path: str = "") -> None:
        super().__init__(message)
        self.image_path = image_path


def build_record(
    *,
    analysis_id: str,
    device_id: str,
    zone: str,
    camera_angle: int,
    analysis: dict[str, Any],
    local_image_name: str,
    local_image_path: str,
    image_sha256: str,
    server_timestamp: Any,
) -> dict[str, Any]:
    return {
        "analysis_id": analysis_id,
        "device_id": device_id,
        "zone": zone,
        "camera_angle": camera_angle,
        "is_rice_field": analysis["is_rice_field"],
        "classification": analysis["classification"],
        "confidence": analysis["confidence"],
        "reason": analysis["reason"],
        "visible_evidence": analysis["visible_evidence"],
        "local_image_name": local_image_name,
        "local_image_path": local_image_path,
        "image_sha256": image_sha256,
        "firebase_image_path": "",
        "image_download_url": "",
        "captured_at": server_timestamp,
        "analyzed_at": server_timestamp,
        "source": "raspberry_pi_test_upload",
        "status": "completed",
    }


class FirebaseService:
    def __init__(self, database: Any) -> None:
        self.database = database

    @classmethod
    def from_settings(cls, settings: Settings) -> "FirebaseService":
        credential_path = settings.firebase_service_account_path
        if credential_path is None or not credential_path.is_file():
            raise FirebaseConfigurationError(
                "Firebase service-account file is missing or unreadable."
            )
        try:
            credential = credentials.Certificate(str(credential_path))
            app = firebase_admin.initialize_app(
                credential,
                {
                    "projectId": settings.firebase_project_id,
                },
                name=f"phase1-{uuid.uuid4().hex}",
            )
            return cls(firestore.client(app=app))
        except Exception as exc:
            raise FirebaseAuthenticationError(
                "Firebase initialization/authentication failed. Check the project and service account."
            ) from exc

    def save_analysis(
        self,
        *,
        image: ValidatedImage,
        analysis: dict[str, Any],
        zone: str,
        camera_angle: int,
        device_id: str,
        image_directory: str | Path,
    ) -> tuple[str, dict[str, Any]]:
        analysis_id = uuid.uuid4().hex
        date_prefix = datetime.now(timezone.utc).strftime("%Y/%m/%d")
        relative_image_path = Path("stored_images") / date_prefix / f"{analysis_id}{image.suffix}"
        image_root = Path(image_directory).resolve()
        destination = image_root / date_prefix / f"{analysis_id}{image.suffix}"
        try:
            destination.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
            temporary = destination.with_suffix(destination.suffix + ".tmp")
            temporary.write_bytes(image.data)
            os.chmod(temporary, 0o600)
            temporary.replace(destination)
        except OSError as exc:
            raise LocalImageStorageError(
                "Local image save failed; verify storage space and directory permissions."
            ) from exc

        image_hash = hashlib.sha256(image.data).hexdigest()
        record = build_record(
            analysis_id=analysis_id,
            device_id=device_id,
            zone=zone,
            camera_angle=camera_angle,
            analysis=analysis,
            local_image_name=image.source_path.name,
            local_image_path=str(relative_image_path),
            image_sha256=image_hash,
            server_timestamp=firestore.SERVER_TIMESTAMP,
        )
        try:
            self.database.collection("rice_field_analyses").document(analysis_id).set(record)
        except Exception as exc:
            raise FirestoreWriteError(
                "Cloud Firestore write failed; analysis was queued locally.",
                image_path=str(destination),
            ) from exc
        return analysis_id, record


def queue_failed_analysis(
    queue_directory: str | Path,
    *,
    image: ValidatedImage,
    analysis: dict[str, Any],
    zone: str,
    camera_angle: int,
    device_id: str,
    error_message: str,
    existing_local_image_path: str = "",
) -> Path:
    queue_dir = Path(queue_directory).resolve()
    queue_dir.mkdir(parents=True, exist_ok=True, mode=0o700)
    analysis_id = uuid.uuid4().hex
    if existing_local_image_path:
        queued_image_name = existing_local_image_path
    else:
        queued_image = queue_dir / f"{analysis_id}{image.suffix}"
        queued_image.write_bytes(image.data)
        try:
            os.chmod(queued_image, 0o600)
        except OSError:
            pass
        queued_image_name = queued_image.name
    payload = {
        "analysis_id": analysis_id,
        "device_id": device_id,
        "zone": zone,
        "camera_angle": camera_angle,
        **analysis,
        "local_image_name": image.source_path.name,
        "queued_image_path": queued_image_name,
        "image_sha256": hashlib.sha256(image.data).hexdigest(),
        "source": "raspberry_pi_test_upload",
        "status": "pending_firebase_retry",
        "queued_at": datetime.now(timezone.utc).isoformat(),
        "error": error_message,
    }
    queue_file = queue_dir / f"{analysis_id}.json"
    queue_file.write_text(json.dumps(payload, indent=2), encoding="utf-8")
    try:
        os.chmod(queue_file, 0o600)
    except OSError:
        pass
    return queue_file
