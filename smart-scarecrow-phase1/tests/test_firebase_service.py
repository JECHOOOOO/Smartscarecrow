import json

import pytest

from services.firebase_service import (
    FirebaseService,
    FirestoreWriteError,
    build_record,
    queue_failed_analysis,
)
from services.image_service import ValidatedImage


ANALYSIS = {
    "is_rice_field": True,
    "classification": "HEALTHY",
    "confidence": 90,
    "reason": "Green rice is visible.",
    "visible_evidence": ["Green foliage"],
}


def image(tmp_path):
    return ValidatedImage(tmp_path / "rice.jpg", b"bytes", "image/jpeg", ".jpg", 10, 10, False)


def test_firebase_record_format():
    stamp = object()
    record = build_record(
        analysis_id="abc",
        device_id="raspberry-pi-scarecrow-01",
        zone="A",
        camera_angle=45,
        analysis=ANALYSIS,
        local_image_name="rice.jpg",
        local_image_path="stored_images/abc.jpg",
        image_sha256="abc123",
        server_timestamp=stamp,
    )
    assert record["analysis_id"] == "abc"
    assert record["captured_at"] is stamp
    assert record["analyzed_at"] is stamp
    assert record["status"] == "completed"


class BrokenDocument:
    def set(self, _record):
        raise RuntimeError("mock Firestore failure")


class BrokenCollection:
    def document(self, _analysis_id):
        return BrokenDocument()


class BrokenDatabase:
    def collection(self, _name):
        return BrokenCollection()


def test_firestore_failure_is_controlled(tmp_path):
    service = FirebaseService(BrokenDatabase())
    with pytest.raises(FirestoreWriteError) as caught:
        service.save_analysis(
            image=image(tmp_path),
            analysis=ANALYSIS,
            zone="A",
            camera_angle=45,
            device_id="device",
            image_directory=tmp_path / "stored_images",
        )
    assert caught.value.image_path.endswith(".jpg")
    assert (tmp_path / "stored_images").is_dir()


def test_failure_queue_preserves_result_and_image(tmp_path):
    queued = queue_failed_analysis(
        tmp_path / "queue",
        image=image(tmp_path),
        analysis=ANALYSIS,
        zone="A",
        camera_angle=45,
        device_id="device",
        error_message="Cloud Firestore write failed",
    )
    payload = json.loads(queued.read_text(encoding="utf-8"))
    assert payload["classification"] == "HEALTHY"
    assert payload["status"] == "pending_firebase_retry"
    assert (queued.parent / payload["queued_image_path"]).is_file()
