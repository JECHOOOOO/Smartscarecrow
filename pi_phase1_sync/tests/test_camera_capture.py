"""Tests for USB webcam telemetry and on-demand capture endpoint logic."""

from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import time

from camera_capture import update_camera_telemetry
from live_server import capture_latest_frame, save_uploaded_image


def test_update_camera_telemetry_preserves_existing_sensors(tmp_path: Path) -> None:
    telemetry_path = tmp_path / "telemetry.json"
    telemetry_path.write_text(
        json.dumps(
            {
                "temperature": 31.2,
                "humidity": 72,
                "esp32_online": True,
                "configured_components": ["esp32_online"],
            }
        ),
        encoding="utf-8",
    )

    now = datetime(2026, 11, 28, 14, 0, tzinfo=timezone.utc)
    updated = update_camera_telemetry(
        telemetry_path,
        camera_online=True,
        device="/dev/video0",
        now=now,
    )

    assert updated["temperature"] == 31.2
    assert updated["esp32_online"] is True
    assert updated["camera_online"] is True
    assert "esp32_online" in updated["configured_components"]
    assert "camera_online" in updated["configured_components"]
    assert updated["readings_at"] == now.isoformat()


def test_capture_latest_frame_succeeds_for_fresh_jpeg(tmp_path: Path) -> None:
    live_dir = tmp_path / "live"
    capture_dir = tmp_path / "test_images"
    frame_path = live_dir / "camera" / "live.jpg"
    frame_path.parent.mkdir(parents=True)
    frame_path.write_bytes(b"\xff\xd8\xff\xe0" + b"\x00" * 512 + b"\xff\xd9")

    ok, payload, status = capture_latest_frame(live_dir, capture_dir)
    assert ok is True
    assert status == 200
    saved = capture_dir / str(payload["filename"])
    assert saved.is_file()
    assert saved.read_bytes().startswith(b"\xff\xd8")


def test_capture_latest_frame_rejects_missing_or_stale_frame(tmp_path: Path) -> None:
    live_dir = tmp_path / "live"
    capture_dir = tmp_path / "test_images"

    ok, _, status = capture_latest_frame(live_dir, capture_dir)
    assert ok is False
    assert status == 503

    frame_path = live_dir / "camera" / "live.jpg"
    frame_path.parent.mkdir(parents=True)
    frame_path.write_bytes(b"\xff\xd8\xff\xe0" + b"\x00" * 512)
    old_time = time.time() - 30
    os.utime(frame_path, (old_time, old_time))

    ok, payload, status = capture_latest_frame(live_dir, capture_dir, max_age_seconds=10)
    assert ok is False
    assert status == 503
    assert "stale" in str(payload["error"]).lower()


def test_save_uploaded_image_accepts_jpg_png_webp(tmp_path: Path) -> None:
    capture_dir = tmp_path / "test_images"
    samples = [
        (b"\xff\xd8\xff\xe0" + b"\x00" * 512 + b"\xff\xd9", ".jpg"),
        (b"\x89PNG\r\n\x1a\n" + b"\x00" * 512, ".png"),
        (b"RIFF\x00\x02\x00\x00WEBP" + b"\x00" * 512, ".webp"),
    ]
    for data, expected_ext in samples:
        ok, payload, status = save_uploaded_image(capture_dir, data)
        assert ok is True
        assert status == 200
        filename = str(payload["filename"])
        assert filename.endswith(expected_ext)
        saved = capture_dir / filename
        assert saved.is_file()
        assert saved.read_bytes() == data


def test_save_uploaded_image_rejects_invalid_and_oversized(tmp_path: Path) -> None:
    capture_dir = tmp_path / "test_images"

    ok, _, status = save_uploaded_image(capture_dir, b"tiny")
    assert ok is False
    assert status == 400

    ok, _, status = save_uploaded_image(capture_dir, b"not-an-image-" * 40)
    assert ok is False
    assert status == 400

    big_jpeg = b"\xff\xd8\xff\xe0" + b"\x00" * 1024
    ok, _, status = save_uploaded_image(capture_dir, big_jpeg, max_bytes=512)
    assert ok is False
    assert status == 413
