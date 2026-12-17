"""Unit tests for strict 3-rule detector, 1080p Motion Auto-Zoom Crop, and YOLOv8n parsing."""

from __future__ import annotations

from services.detector import (
    COCO_CLASSES,
    MotionZoomTracker,
    classify_object_label,
    compute_zoom_crop,
    parse_yolo_output,
    summarize_detections,
)


def test_classify_object_label_strict_three_rules() -> None:
    assert classify_object_label("person") == "HUMAN"
    assert classify_object_label("bird") == "ANIMALS/BIRDS"
    assert classify_object_label("dog") == "ANIMALS/BIRDS"
    assert classify_object_label("cat") == "ANIMALS/BIRDS"
    assert classify_object_label("cow") == "ANIMALS/BIRDS"
    assert classify_object_label("chair") is None
    assert classify_object_label("bottle") is None
    assert classify_object_label("tvmonitor") is None


def test_coco_classes_strict_three_rules() -> None:
    assert len(COCO_CLASSES) == 80
    assert classify_object_label(COCO_CLASSES[0]) == "HUMAN"
    assert classify_object_label(COCO_CLASSES[14]) == "ANIMALS/BIRDS"  # bird
    assert classify_object_label(COCO_CLASSES[19]) == "ANIMALS/BIRDS"  # cow
    assert classify_object_label(COCO_CLASSES[2]) is None  # car
    assert classify_object_label(COCO_CLASSES[56]) is None  # chair


def test_summarize_detections_human_and_animal() -> None:
    summary = summarize_detections(
        [
            {"label": "person", "confidence": 92.4},
            {"label": "bird", "confidence": 81.2, "from_zoom": True},
            {"label": "chair", "confidence": 99.0},
        ],
        model_name="YOLOv8n-ONNX",
        capture_resolution="1920x1080",
        motion_active=True,
        zoom_crops=1,
    )
    assert summary["detector_ready"] is True
    assert summary["top_label"] == "HUMAN"
    assert summary["top_confidence"] == 92
    assert summary["scores"] == {"human": 92, "animals_birds": 81, "field": 8}
    assert len(summary["objects"]) == 2
    assert summary["model"] == "YOLOv8n-ONNX"
    assert summary["capture_resolution"] == "1920x1080"
    assert summary["motion_active"] is True
    assert summary["zoom_crops"] == 1


def test_summarize_detections_empty_means_field() -> None:
    summary = summarize_detections([])
    assert summary["top_label"] == "FIELD"
    assert summary["top_confidence"] == 100
    assert summary["scores"] == {"human": 0, "animals_birds": 0, "field": 100}


def test_compute_zoom_crop_expands_distant_small_bird() -> None:
    # Tiny 20x20 bird in a 1920x1080 frame near the top-right sky
    crop = compute_zoom_crop(1920, 1080, (1860, 40, 1880, 60))
    assert crop is not None
    x1, y1, x2, y2 = crop
    assert 0 <= x1 < x2 <= 1920
    assert 0 <= y1 < y2 <= 1080
    assert (x2 - x1) == 320
    assert (y2 - y1) == 320
    # Bird must lie strictly inside the zoom crop
    assert x1 <= 1860 and 1880 <= x2
    assert y1 <= 40 and 60 <= y2

    # Huge close-up object covering most of the frame needs no zoom crop
    assert compute_zoom_crop(1920, 1080, (100, 50, 1750, 1000)) is None


def test_parse_yolo_output_parses_bird_and_ignores_chair() -> None:
    try:
        import numpy as np  # type: ignore
    except ImportError:
        return  # Skip tensor check when numpy is not installed on Windows host

    # Synthetic (1, 84, 3) tensor: [0]=bird (0.82), [1]=chair (0.99, ignored), [2]=person (0.76)
    raw = np.zeros((1, 84, 3), dtype=np.float32)
    # Bird at center (320, 320), 60x60 in 640x640 letterbox
    raw[0, 0:4, 0] = [320.0, 320.0, 60.0, 60.0]
    raw[0, 4 + 14, 0] = 0.82  # COCO bird
    # Chair (ignored)
    raw[0, 0:4, 1] = [200.0, 200.0, 100.0, 100.0]
    raw[0, 4 + 56, 1] = 0.99  # COCO chair
    # Person
    raw[0, 0:4, 2] = [160.0, 320.0, 80.0, 160.0]
    raw[0, 4 + 0, 2] = 0.76  # COCO person

    results = parse_yolo_output(
        raw,
        scale=1.0,
        pad_x=0,
        pad_y=0,
        img_w=640,
        img_h=640,
        human_threshold=0.55,
        animal_threshold=0.45,
    )
    categories = {item[0] for item in results}
    assert categories == {"ANIMALS/BIRDS", "HUMAN"}
    assert len(results) == 2


def test_motion_zoom_tracker_detects_fast_moving_bird() -> None:
    try:
        import cv2  # type: ignore
        import numpy as np  # type: ignore
    except ImportError:
        return  # Skip OpenCV motion check when cv2 is not installed on Windows host

    tracker = MotionZoomTracker()
    bg = np.full((1080, 1920, 3), 90, dtype=np.uint8)
    # Frame 1 initializes background
    m1, crops1 = tracker.update(bg, cv2, np)
    assert m1 == [] and crops1 == []

    # Frame 2 adds a fast-moving 28x28 distant bird at (1400, 300)
    frame2 = bg.copy()
    cv2.rectangle(frame2, (1400, 300), (1428, 328), (245, 245, 245), -1)
    m2, crops2 = tracker.update(frame2, cv2, np)
    assert len(m2) >= 1
    assert len(crops2) >= 1
    cx1, cy1, cx2, cy2 = crops2[0]
    assert cx1 <= 1400 and 1428 <= cx2
    assert cy1 <= 300 and 328 <= cy2


def test_yolov8n_keeps_held_bird_photo_inside_human_box() -> None:
    """When testing by holding up a bird photo in front of yourself, YOLOv8n must NOT suppress it."""
    from pathlib import Path
    from services.detector import RealtimeDetector

    det = RealtimeDetector.__new__(RealtimeDetector)
    det.ready = True
    det._cv2 = object()
    det._np = object()
    det._backend = "yolo_ort"
    det.model_name = "YOLOv8n-ONNX"
    det.status_message = "YOLOv8n ONNX + Motion Zoom active"
    det._cycle_count = 1  # Next increment -> 2 (full-frame pass)
    det._prev_full_boxes = []
    det._prev_full_ts = 0.0
    det._prev_zoom_boxes = []
    det._prev_zoom_ts = 0.0
    det.last_motion_regions = []

    class _NoMotion:
        def update(self, _f, _c, _n):
            return [], []

    det._motion_tracker = _NoMotion()  # type: ignore[assignment]
    det._infer_region = lambda _img, is_zoom_crop=False: [  # type: ignore[method-assign]
        ("HUMAN", "person", 0.91, 100, 50, 1800, 1050),
        ("ANIMALS/BIRDS", "bird", 0.42, 700, 400, 1100, 750),
    ]

    class _FakeFrame:
        shape = (1080, 1920, 3)

    boxes, summary = det.detect_frame(_FakeFrame())
    categories = {b["category"] for b in boxes}
    assert categories == {"HUMAN", "ANIMALS/BIRDS"}
    assert summary["scores"]["human"] == 91
    assert summary["scores"]["animals_birds"] == 42
