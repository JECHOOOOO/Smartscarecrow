"""Unit tests for Gemini 3.1 Flash-Lite Eagle-Eye response parsing, budgeting, and box fusion."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from services.detector import merge_detection_boxes, summarize_detections
from services.eagle_eye import (
    GeminiEagleEyeDetector,
    parse_eagle_eye_full_response,
    parse_eagle_eye_response,
)


def test_parse_eagle_eye_response_handles_fenced_json_and_strict_rules() -> None:
    raw = """```json
    {
      "detections": [
        {"category": "ANIMALS/BIRDS", "label": "parrot", "confidence": 92, "box_2d": [540, 160, 680, 260]},
        {"category": "ANIMALS/BIRDS", "label": "sticker", "confidence": 75, "box_2d": [100, 700, 200, 800]},
        {"category": "HUMAN", "label": "hand", "confidence": 78, "box_2d": [520, 10, 700, 280]},
        {"category": "OBJECT", "label": "phone", "confidence": 99, "box_2d": [500, 140, 700, 280]},
        {"category": "ANIMALS/BIRDS", "label": "bird", "confidence": 40, "box_2d": [100, 100, 200, 200]}
      ]
    }
    ```"""
    boxes = parse_eagle_eye_response(raw)
    assert len(boxes) == 2
    assert boxes[0]["category"] == "ANIMALS/BIRDS"
    assert boxes[0]["confidence"] == 92
    assert boxes[0]["from_eagle_eye"] is True
    assert abs(boxes[0]["nx1"] - 0.16) < 1e-6
    assert abs(boxes[0]["ny1"] - 0.54) < 1e-6
    assert abs(boxes[0]["nx2"] - 0.26) < 1e-6
    assert abs(boxes[0]["ny2"] - 0.68) < 1e-6
    assert boxes[1]["category"] == "HUMAN"
    assert boxes[1]["confidence"] == 78

    assert parse_eagle_eye_response("not json") == []
    assert parse_eagle_eye_response("") == []


def test_eagle_eye_should_run_enforces_smart_trigger_cooldown_and_daily_cap() -> None:
    det = GeminiEagleEyeDetector(
        api_key="test",
        model="gemini-3.1-flash-lite",
        daily_limit=2,
        viewer_interval_sec=15.0,
        motion_interval_sec=20.0,
        client=object(),
    )
    t0 = 100.0
    day1 = datetime(2026, 12, 17, 12, 0, 0, tzinfo=timezone.utc)

    # Idle (no viewer, no motion) -> never runs
    assert det.should_run(viewer_active=False, motion_active=False, now_mono=t0, now_utc=day1) is False

    # Skip when local YOLOv8n already detected an animal/bird OR scene did not change
    assert det.should_run(viewer_active=True, motion_active=True, local_has_animal=True, now_mono=t0, now_utc=day1) is False
    assert det.should_run(viewer_active=True, motion_active=False, scene_changed=False, now_mono=t0, now_utc=day1) is False

    # Viewer active + scene changed -> runs
    assert det.should_run(viewer_active=True, motion_active=False, now_mono=t0, now_utc=day1) is True
    det.last_call_mono = t0
    det.calls_today = 1

    # Too soon (< 15.0s) -> blocked
    assert det.should_run(viewer_active=True, motion_active=True, now_mono=t0 + 10.0, now_utc=day1) is False

    # After 16.0s -> allowed when viewer active, still blocked for motion-only (< 20.0s)
    assert det.should_run(viewer_active=False, motion_active=True, now_mono=t0 + 16.0, now_utc=day1) is False
    assert det.should_run(viewer_active=True, motion_active=False, now_mono=t0 + 16.0, now_utc=day1) is True

    # Hit daily cap -> blocked until next UTC day
    det.calls_today = 2
    assert det.should_run(viewer_active=True, motion_active=True, now_mono=t0 + 30.0, now_utc=day1) is False

    day2 = day1 + timedelta(days=1)
    assert det.should_run(viewer_active=True, motion_active=False, now_mono=t0 + 30.0, now_utc=day2) is True
    assert det.calls_today == 0


def test_merge_detection_boxes_fuses_yolo_and_eagle_eye_cleanly() -> None:
    yolo_boxes = [
        {
            "category": "HUMAN",
            "label": "person",
            "confidence": 65,
            "nx1": 0.02,
            "ny1": 0.50,
            "nx2": 0.28,
            "ny2": 0.72,
            "from_zoom": False,
        }
    ]
    eagle_boxes = [
        {
            "category": "HUMAN",
            "label": "person",
            "confidence": 82,
            "nx1": 0.02,
            "ny1": 0.50,
            "nx2": 0.28,
            "ny2": 0.72,
            "from_zoom": False,
            "from_eagle_eye": True,
        },
        {
            "category": "ANIMALS/BIRDS",
            "label": "bird",
            "confidence": 94,
            "nx1": 0.16,
            "ny1": 0.54,
            "nx2": 0.25,
            "ny2": 0.67,
            "from_zoom": False,
            "from_eagle_eye": True,
        },
    ]
    merged = merge_detection_boxes(yolo_boxes, eagle_boxes)
    assert len(merged) == 2
    assert merged[0]["category"] == "ANIMALS/BIRDS"
    assert merged[0]["confidence"] == 94
    assert merged[1]["category"] == "HUMAN"
    assert merged[1]["confidence"] == 65
    assert not merged[1].get("from_eagle_eye")


def test_parse_eagle_eye_full_response_distinguishes_indoor_vs_printed_rice_field() -> None:
    indoor_json = """{
      "field_detected": false,
      "field_confidence": 0,
      "detections": []
    }"""
    indoor = parse_eagle_eye_full_response(indoor_json)
    assert indoor["field_detected"] is False
    assert indoor["field_confidence"] == 0
    assert indoor["field_box_norm"] is None

    summary_indoor = summarize_detections(
        [],
        field_detected=indoor["field_detected"],
        field_confidence=indoor["field_confidence"],
    )
    assert summary_indoor["top_label"] == "NO FIELD"
    assert summary_indoor["scores"]["field"] == 0

    printed_field_json = """{
      "field_detected": true,
      "field_confidence": 94,
      "field_box_2d": [200, 150, 820, 760],
      "detections": []
    }"""
    field = parse_eagle_eye_full_response(printed_field_json)
    assert field["field_detected"] is True
    assert field["field_confidence"] == 94
    assert field["field_box_norm"] == (0.15, 0.2, 0.76, 0.82)

    summary_field = summarize_detections(
        [],
        field_detected=field["field_detected"],
        field_confidence=field["field_confidence"],
        auto_captured=True,
    )
    assert summary_field["top_label"] == "FIELD"
    assert summary_field["top_confidence"] == 94
    assert summary_field["scores"]["field"] == 94
    assert summary_field["auto_captured"] is True


def test_frame_changed_significantly_detects_local_25pct_photo_swap() -> None:
    try:
        import numpy as np  # type: ignore
    except ImportError:
        return
    from services.eagle_eye import frame_changed_significantly

    bg = np.full((36, 64), 120, dtype=np.uint8)
    # Swap only a ~20% region in the center by +25 intensity (global mean diff = ~5.0, p90 >= 25)
    swapped = bg.copy()
    swapped[10:26, 20:48] = 145
    assert frame_changed_significantly(bg, swapped) is True
    assert frame_changed_significantly(bg, bg.copy()) is False
