"""Strict 3-category local realtime object detector: HUMAN, ANIMALS/BIRDS, FIELD."""

from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path
from typing import Any


# Standard MobileNet-SSD (PASCAL VOC 21 classes)
MOBILENET_SSD_CLASSES = (
    "background",
    "aeroplane",
    "bicycle",
    "bird",
    "boat",
    "bottle",
    "bus",
    "car",
    "cat",
    "chair",
    "cow",
    "diningtable",
    "dog",
    "horse",
    "motorbike",
    "person",
    "pottedplant",
    "sheep",
    "sofa",
    "train",
    "tvmonitor",
)

ANIMAL_OR_BIRD_LABELS = {
    "bird",
    "cat",
    "cow",
    "dog",
    "horse",
    "sheep",
    "bear",
    "elephant",
    "zebra",
    "giraffe",
}

CATEGORY_COLORS_BGR = {
    "HUMAN": (220, 110, 30),         # Blue
    "ANIMALS/BIRDS": (20, 120, 235), # Orange-red
    "FIELD": (75, 145, 35),          # Green
}


def classify_object_label(raw_label: str) -> str | None:
    """Strictly map to HUMAN or ANIMALS/BIRDS only; ignore all other objects."""
    label = raw_label.strip().lower()
    if label == "person":
        return "HUMAN"
    if label in ANIMAL_OR_BIRD_LABELS:
        return "ANIMALS/BIRDS"
    return None


def summarize_detections(
    raw_objects: list[dict[str, Any]],
    *,
    detector_ready: bool = True,
    status_message: str = "",
    now: datetime | None = None,
) -> dict[str, Any]:
    """Summarize raw detections strictly into Human, Animals/Birds, and Field percentages."""
    scores = {"human": 0, "animals_birds": 0, "field": 0}
    filtered: list[dict[str, Any]] = []

    for item in raw_objects:
        raw_label = str(item.get("label", "")).strip().lower()
        category = classify_object_label(raw_label)
        if category is None:
            continue
        conf_val = int(round(float(item.get("confidence", 0))))
        conf_val = max(0, min(100, conf_val))
        key = "human" if category == "HUMAN" else "animals_birds"
        if conf_val > scores[key]:
            scores[key] = conf_val
        filtered.append(
            {
                "category": category,
                "label": raw_label,
                "confidence": conf_val,
            }
        )

    filtered.sort(key=lambda obj: obj["confidence"], reverse=True)

    if not detector_ready:
        top_label = "UNAVAILABLE"
        top_confidence = 0
    else:
        max_intruder = max(scores["human"], scores["animals_birds"])
        scores["field"] = max(0, 100 - max_intruder)
        if max_intruder == 0:
            top_label = "FIELD"
            top_confidence = 100
        else:
            top_obj = filtered[0]
            top_label = top_obj["category"]
            top_confidence = top_obj["confidence"]

    return {
        "detector_ready": detector_ready,
        "status_message": status_message,
        "top_label": top_label,
        "top_confidence": top_confidence,
        "scores": scores,
        "objects": filtered[:3],
        "updated_at": (now or datetime.now(timezone.utc)).isoformat(),
    }


def _center_inside(inner: tuple[int, int, int, int], outer: tuple[int, int, int, int]) -> bool:
    cx = (inner[0] + inner[2]) / 2.0
    cy = (inner[1] + inner[3]) / 2.0
    return outer[0] <= cx <= outer[2] and outer[1] <= cy <= outer[3]


class RealtimeDetector:
    """Runs strict 3-rule MobileNet-SSD detection via OpenCV DNN."""

    def __init__(
        self,
        model_dir: Path,
        *,
        confidence_threshold: float = 0.70,
    ) -> None:
        self.model_dir = model_dir
        self.confidence_threshold = confidence_threshold
        self._cv2: Any = None
        self._np: Any = None
        self._net: Any = None
        self.ready = False
        self.status_message = "Initializing detector..."
        self._load()

    def _load(self) -> None:
        try:
            import cv2  # type: ignore
            import numpy as np  # type: ignore

            self._cv2 = cv2
            self._np = np
        except ImportError:
            self.ready = False
            self.status_message = "OpenCV (python3-opencv) not installed on Pi."
            return

        prototxt = self.model_dir / "MobileNetSSD_deploy.prototxt"
        weights = self.model_dir / "MobileNetSSD_deploy.caffemodel"
        if not prototxt.is_file() or not weights.is_file():
            self.ready = False
            self.status_message = "Model files missing. Run download_detector_model.py."
            return

        try:
            self._net = self._cv2.dnn.readNetFromCaffe(str(prototxt), str(weights))
            self.ready = True
            self.status_message = "Strict 3-rule detector active"
        except Exception as exc:
            self.ready = False
            self.status_message = f"Detector load failed: {type(exc).__name__}"

    def detect_frame(
        self,
        frame: Any,
    ) -> tuple[list[tuple[str, str, int, int, int, int, int]], dict[str, Any]]:
        """Run MobileNet-SSD inference on a BGR frame and return (clean_boxes, summary)."""
        if not self.ready or self._cv2 is None or self._np is None or self._net is None:
            summary = summarize_detections(
                [],
                detector_ready=False,
                status_message=self.status_message,
            )
            return [], summary

        h, w = frame.shape[:2]
        scale = min(300.0 / w, 300.0 / h)
        new_w = int(round(w * scale))
        new_h = int(round(h * scale))
        pad_x = (300 - new_w) // 2
        pad_y = (300 - new_h) // 2
        resized = self._cv2.resize(frame, (new_w, new_h))
        canvas = self._np.full((300, 300, 3), 127, dtype=self._np.uint8)
        canvas[pad_y : pad_y + new_h, pad_x : pad_x + new_w] = resized

        blob = self._cv2.dnn.blobFromImage(canvas, 0.007843, (300, 300), 127.5)
        self._net.setInput(blob)
        detections = self._net.forward()

        candidates: list[tuple[str, str, float, int, int, int, int]] = []
        nms_boxes: list[list[int]] = []
        nms_scores: list[float] = []

        for i in range(detections.shape[2]):
            confidence = float(detections[0, 0, i, 2])
            if confidence < self.confidence_threshold:
                continue
            class_id = int(detections[0, 0, i, 1])
            if not (0 <= class_id < len(MOBILENET_SSD_CLASSES)):
                continue
            raw_label = MOBILENET_SSD_CLASSES[class_id]
            category = classify_object_label(raw_label)
            if category is None:
                continue
            bx1 = (float(detections[0, 0, i, 3]) * 300.0 - pad_x) / scale
            by1 = (float(detections[0, 0, i, 4]) * 300.0 - pad_y) / scale
            bx2 = (float(detections[0, 0, i, 5]) * 300.0 - pad_x) / scale
            by2 = (float(detections[0, 0, i, 6]) * 300.0 - pad_y) / scale
            x1 = max(0, min(w - 1, int(round(bx1))))
            y1 = max(0, min(h - 1, int(round(by1))))
            x2 = max(0, min(w - 1, int(round(bx2))))
            y2 = max(0, min(h - 1, int(round(by2))))
            if x2 - x1 < 24 or y2 - y1 < 24:
                continue
            dx = int((x2 - x1) * 0.08)
            dy = int((y2 - y1) * 0.08)
            x1, y1, x2, y2 = x1 + dx, y1 + dy, x2 - dx, y2 - dy
            candidates.append((category, raw_label, confidence, x1, y1, x2, y2))
            nms_boxes.append([x1, y1, x2 - x1, y2 - y1])
            nms_scores.append(confidence)

        kept: list[tuple[str, str, int, int, int, int, int]] = []
        if candidates:
            indices = self._cv2.dnn.NMSBoxes(
                nms_boxes,
                nms_scores,
                self.confidence_threshold,
                0.40,
            )
            flat_indices = (
                [int(idx) for idx in indices.flatten()]
                if hasattr(indices, "flatten")
                else [int(idx) for idx in indices]
            )
            for idx in flat_indices:
                category, raw_label, confidence, x1, y1, x2, y2 = candidates[idx]
                pct = max(0, min(100, int(round(confidence * 100))))
                kept.append((category, raw_label, pct, x1, y1, x2, y2))

        # Suppress noisy animal/bird false positives inside a human box
        human_boxes = [(x1, y1, x2, y2) for cat, _, _, x1, y1, x2, y2 in kept if cat == "HUMAN"]
        clean_boxes: list[tuple[str, str, int, int, int, int, int]] = []
        for item in kept:
            cat, raw_label, pct, x1, y1, x2, y2 = item
            if cat == "ANIMALS/BIRDS" and any(
                _center_inside((x1, y1, x2, y2), hb) for hb in human_boxes
            ):
                continue
            clean_boxes.append(item)

        clean_boxes.sort(key=lambda item: item[2], reverse=True)
        clean_boxes = clean_boxes[:2]  # Keep overlay clutter-free (top 2 max)

        raw_objects = [
            {"label": raw_label, "confidence": pct}
            for _, raw_label, pct, _, _, _, _ in clean_boxes
        ]
        summary = summarize_detections(
            raw_objects,
            detector_ready=True,
            status_message=self.status_message,
        )
        return clean_boxes, summary

    def annotate_frame(
        self,
        frame: Any,
        clean_boxes: list[tuple[str, str, int, int, int, int, int]],
    ) -> Any:
        """Draw cached detection boxes or FIELD banner onto a copy of a BGR frame (<1ms)."""
        if self._cv2 is None:
            return frame

        annotated = frame.copy()
        for category, _raw_label, pct, x1, y1, x2, y2 in clean_boxes:
            color = CATEGORY_COLORS_BGR.get(category, (0, 200, 0))
            self._cv2.rectangle(annotated, (x1, y1), (x2, y2), color, 1)
            corner = max(10, min(20, (x2 - x1) // 5, (y2 - y1) // 5))
            self._cv2.line(annotated, (x1, y1), (x1 + corner, y1), color, 3)
            self._cv2.line(annotated, (x1, y1), (x1, y1 + corner), color, 3)
            self._cv2.line(annotated, (x2, y1), (x2 - corner, y1), color, 3)
            self._cv2.line(annotated, (x2, y1), (x2, y1 + corner), color, 3)
            self._cv2.line(annotated, (x1, y2), (x1 + corner, y2), color, 3)
            self._cv2.line(annotated, (x1, y2), (x1, y2 - corner), color, 3)
            self._cv2.line(annotated, (x2, y2), (x2 - corner, y2), color, 3)
            self._cv2.line(annotated, (x2, y2), (x2, y2 - corner), color, 3)

            text = f"{category} {pct}%"
            (tw, th), _ = self._cv2.getTextSize(
                text, self._cv2.FONT_HERSHEY_SIMPLEX, 0.48, 1
            )
            label_y = max(th + 8, y1)
            self._cv2.rectangle(
                annotated,
                (x1, label_y - th - 8),
                (x1 + tw + 10, label_y),
                color,
                -1,
            )
            self._cv2.putText(
                annotated,
                text,
                (x1 + 5, label_y - 4),
                self._cv2.FONT_HERSHEY_SIMPLEX,
                0.48,
                (255, 255, 255),
                1,
                self._cv2.LINE_AA,
            )

        if not clean_boxes:
            banner = "FIELD 100%"
            color = CATEGORY_COLORS_BGR["FIELD"]
            (tw, th), _ = self._cv2.getTextSize(
                banner, self._cv2.FONT_HERSHEY_SIMPLEX, 0.50, 1
            )
            self._cv2.rectangle(annotated, (10, 10), (10 + tw + 14, 10 + th + 12), color, -1)
            self._cv2.putText(
                annotated,
                banner,
                (17, 10 + th + 5),
                self._cv2.FONT_HERSHEY_SIMPLEX,
                0.50,
                (255, 255, 255),
                1,
                self._cv2.LINE_AA,
            )

        return annotated

    def process_jpeg(
        self,
        jpeg_bytes: bytes,
        *,
        quality: int = 65,
    ) -> tuple[bytes, dict[str, Any]]:
        if not self.ready or self._cv2 is None or self._np is None or self._net is None:
            summary = summarize_detections(
                [],
                detector_ready=False,
                status_message=self.status_message,
            )
            return jpeg_bytes, summary

        arr = self._np.frombuffer(jpeg_bytes, dtype=self._np.uint8)
        frame = self._cv2.imdecode(arr, self._cv2.IMREAD_COLOR)
        if frame is None:
            summary = summarize_detections(
                [],
                detector_ready=True,
                status_message="Frame decode skipped",
            )
            return jpeg_bytes, summary

        clean_boxes, summary = self.detect_frame(frame)
        annotated = self.annotate_frame(frame, clean_boxes)
        ok, encoded = self._cv2.imencode(
            ".jpg",
            annotated,
            [int(self._cv2.IMWRITE_JPEG_QUALITY), quality],
        )
        return (encoded.tobytes() if ok else jpeg_bytes), summary
