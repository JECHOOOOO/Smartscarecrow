"""Unit tests for strict 3-rule detector: HUMAN, ANIMALS/BIRDS, FIELD."""

from __future__ import annotations

from services.detector import classify_object_label, summarize_detections


def test_classify_object_label_strict_three_rules() -> None:
    assert classify_object_label("person") == "HUMAN"
    assert classify_object_label("bird") == "ANIMALS/BIRDS"
    assert classify_object_label("dog") == "ANIMALS/BIRDS"
    assert classify_object_label("cat") == "ANIMALS/BIRDS"
    assert classify_object_label("cow") == "ANIMALS/BIRDS"
    assert classify_object_label("chair") is None
    assert classify_object_label("bottle") is None
    assert classify_object_label("tvmonitor") is None


def test_summarize_detections_human_and_animal() -> None:
    summary = summarize_detections(
        [
            {"label": "person", "confidence": 92.4},
            {"label": "bird", "confidence": 81.2},
            {"label": "chair", "confidence": 99.0},
        ]
    )
    assert summary["detector_ready"] is True
    assert summary["top_label"] == "HUMAN"
    assert summary["top_confidence"] == 92
    assert summary["scores"] == {"human": 92, "animals_birds": 81, "field": 8}
    assert len(summary["objects"]) == 2


def test_summarize_detections_empty_means_field() -> None:
    summary = summarize_detections([])
    assert summary["top_label"] == "FIELD"
    assert summary["top_confidence"] == 100
    assert summary["scores"] == {"human": 0, "animals_birds": 0, "field": 100}
