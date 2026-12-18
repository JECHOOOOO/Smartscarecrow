"""Strict 3-category local realtime detector: HUMAN, ANIMALS/BIRDS, FIELD.

Supports 1080p Motion-Triggered Auto-Zoom Crop + YOLOv8n ONNX (onnxruntime or OpenCV DNN)
with automatic fallback to MobileNet-SSD. 100% local on Raspberry Pi (zero cloud uploads).
"""

from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path
import time
from typing import Any


# Standard COCO 80 classes (YOLOv8 / YOLO11)
COCO_CLASSES = (
    "person", "bicycle", "car", "motorcycle", "airplane", "bus", "train", "truck", "boat",
    "traffic light", "fire hydrant", "stop sign", "parking meter", "bench",
    "bird", "cat", "dog", "horse", "sheep", "cow", "elephant", "bear", "zebra", "giraffe",
    "backpack", "umbrella", "handbag", "tie", "suitcase", "frisbee", "skis", "snowboard",
    "sports ball", "kite", "baseball bat", "baseball glove", "skateboard", "surfboard",
    "tennis racket", "bottle", "wine glass", "cup", "fork", "knife", "spoon", "bowl",
    "banana", "apple", "sandwich", "orange", "broccoli", "carrot", "hot dog", "pizza",
    "donut", "cake", "chair", "couch", "potted plant", "bed", "dining table", "toilet",
    "tv", "laptop", "mouse", "remote", "keyboard", "cell phone", "microwave", "oven",
    "toaster", "sink", "refrigerator", "book", "clock", "vase", "scissors", "teddy bear",
    "hair drier", "toothbrush",
)

# COCO indices strictly belonging to HUMAN (0) or ANIMALS/BIRDS (14..23)
COCO_TARGET_CLASS_IDS = (0, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23)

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
    "ZOOM_SCAN": (200, 195, 30),     # Cyan-teal viewfinder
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
    model_name: str | None = None,
    capture_resolution: str | None = None,
    motion_active: bool | None = None,
    zoom_crops: int | None = None,
    eagle_eye_active: bool | None = None,
    eagle_eye_model: str | None = None,
    eagle_eye_calls_today: int | None = None,
    field_detected: bool | None = None,
    field_confidence: int | None = None,
    auto_captured: bool | None = None,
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
        entry: dict[str, Any] = {
            "category": category,
            "label": raw_label,
            "confidence": conf_val,
        }
        if item.get("from_zoom"):
            entry["from_zoom"] = True
        if item.get("from_eagle_eye"):
            entry["from_eagle_eye"] = True
        filtered.append(entry)

    filtered.sort(key=lambda obj: obj["confidence"], reverse=True)

    if not detector_ready:
        top_label = "UNAVAILABLE"
        top_confidence = 0
    else:
        max_intruder = max(scores["human"], scores["animals_birds"])
        if field_detected is False:
            scores["field"] = 0
            if max_intruder == 0:
                top_label = "NO FIELD"
                top_confidence = 0
            else:
                top_obj = filtered[0]
                top_label = top_obj["category"]
                top_confidence = top_obj["confidence"]
        elif field_detected is True:
            scores["field"] = max(0, min(100, int(field_confidence or 0)))
            if max_intruder == 0 or scores["field"] > max_intruder:
                top_label = "FIELD"
                top_confidence = scores["field"]
            else:
                top_obj = filtered[0]
                top_label = top_obj["category"]
                top_confidence = top_obj["confidence"]
        else:
            scores["field"] = max(0, 100 - max_intruder)
            if max_intruder == 0:
                top_label = "FIELD"
                top_confidence = 100
            else:
                top_obj = filtered[0]
                top_label = top_obj["category"]
                top_confidence = top_obj["confidence"]

    payload: dict[str, Any] = {
        "detector_ready": detector_ready,
        "status_message": status_message,
        "top_label": top_label,
        "top_confidence": top_confidence,
        "scores": scores,
        "objects": filtered[:3],
        "updated_at": (now or datetime.now(timezone.utc)).isoformat(),
    }
    if model_name is not None:
        payload["model"] = model_name
    if capture_resolution is not None:
        payload["capture_resolution"] = capture_resolution
    if motion_active is not None:
        payload["motion_active"] = bool(motion_active)
    if zoom_crops is not None:
        payload["zoom_crops"] = int(zoom_crops)
    if eagle_eye_active is not None:
        payload["eagle_eye_active"] = bool(eagle_eye_active)
    if eagle_eye_model is not None:
        payload["eagle_eye_model"] = eagle_eye_model
    if eagle_eye_calls_today is not None:
        payload["eagle_eye_calls_today"] = int(eagle_eye_calls_today)
    if field_detected is not None:
        payload["field_detected"] = bool(field_detected)
    if auto_captured is not None:
        payload["auto_captured"] = bool(auto_captured)
    return payload


def compute_zoom_crop(
    frame_w: int,
    frame_h: int,
    box: tuple[int, int, int, int],
    *,
    min_size: int = 320,
    pad_factor: float = 2.4,
    max_area_ratio: float = 0.65,
) -> tuple[int, int, int, int] | None:
    """Expand a motion bounding box into a square high-res zoom crop inside frame bounds.

    Returns None when the crop already covers >= max_area_ratio of the frame (already close-up).
    """
    if frame_w <= 0 or frame_h <= 0:
        return None
    x1, y1, x2, y2 = box
    x1 = max(0, min(frame_w - 1, int(x1)))
    y1 = max(0, min(frame_h - 1, int(y1)))
    x2 = max(x1 + 1, min(frame_w, int(x2)))
    y2 = max(y1 + 1, min(frame_h, int(y2)))

    bw = x2 - x1
    bh = y2 - y1
    if (bw * bh) >= int(frame_w * frame_h * max_area_ratio):
        return None
    cx = (x1 + x2) / 2.0
    cy = (y1 + y2) / 2.0

    max_side = min(frame_w, frame_h)
    side = max(min_size, int(round(max(bw, bh) * pad_factor)))
    if side >= int(max_side * 0.90):
        return None
    side = min(side, max_side)

    crop_x1 = int(round(cx - side / 2.0))
    crop_y1 = int(round(cy - side / 2.0))
    crop_x1 = max(0, min(frame_w - side, crop_x1))
    crop_y1 = max(0, min(frame_h - side, crop_y1))
    crop_x2 = crop_x1 + side
    crop_y2 = crop_y1 + side

    crop_area = (crop_x2 - crop_x1) * (crop_y2 - crop_y1)
    if crop_area >= int(frame_w * frame_h * max_area_ratio):
        return None
    return (crop_x1, crop_y1, crop_x2, crop_y2)


def _merge_boxes(
    boxes: list[tuple[int, int, int, int]],
    margin: int = 40,
) -> list[tuple[int, int, int, int]]:
    merged = list(boxes)
    changed = True
    while changed and len(merged) > 1:
        changed = False
        result: list[tuple[int, int, int, int]] = []
        used = [False] * len(merged)
        for i in range(len(merged)):
            if used[i]:
                continue
            ax1, ay1, ax2, ay2 = merged[i]
            used[i] = True
            for j in range(i + 1, len(merged)):
                if used[j]:
                    continue
                bx1, by1, bx2, by2 = merged[j]
                if not (
                    ax2 + margin < bx1
                    or bx2 + margin < ax1
                    or ay2 + margin < by1
                    or by2 + margin < ay1
                ):
                    ax1 = min(ax1, bx1)
                    ay1 = min(ay1, by1)
                    ax2 = max(ax2, bx2)
                    ay2 = max(ay2, by2)
                    used[j] = True
                    changed = True
            result.append((ax1, ay1, ax2, ay2))
        merged = result
    return merged


class MotionZoomTracker:
    """Ultra-fast (<3ms) OpenCV motion tracker producing 1080p Auto-Zoom Crops for distant/fast birds."""

    def __init__(
        self,
        *,
        analysis_width: int = 480,
        alpha: float = 0.20,
        diff_threshold: int = 22,
        min_contour_area: int = 12,
        max_crops: int = 2,
    ) -> None:
        self.analysis_width = analysis_width
        self.alpha = alpha
        self.diff_threshold = diff_threshold
        self.min_contour_area = min_contour_area
        self.max_crops = max_crops
        self._bg: Any = None
        self._bg_shape: tuple[int, int] | None = None

    def update(
        self,
        frame: Any,
        cv2_mod: Any,
        np_mod: Any,
    ) -> tuple[list[tuple[float, float, float, float]], list[tuple[int, int, int, int]]]:
        """Return (normalized_motion_boxes, pixel_zoom_crops) for a BGR frame."""
        if frame is None or cv2_mod is None or np_mod is None:
            return [], []

        h, w = frame.shape[:2]
        if w <= 0 or h <= 0:
            return [], []

        scale = min(1.0, float(self.analysis_width) / float(w))
        aw = max(64, int(round(w * scale)))
        ah = max(36, int(round(h * scale)))

        small = cv2_mod.resize(frame, (aw, ah)) if scale < 1.0 else frame
        gray = cv2_mod.cvtColor(small, cv2_mod.COLOR_BGR2GRAY)
        gray = cv2_mod.GaussianBlur(gray, (5, 5), 0)

        if self._bg is None or self._bg_shape != (ah, aw):
            self._bg = gray.astype(np_mod.float32)
            self._bg_shape = (ah, aw)
            return [], []

        bg_u8 = cv2_mod.convertScaleAbs(self._bg)
        diff = cv2_mod.absdiff(gray, bg_u8)
        cv2_mod.accumulateWeighted(gray.astype(np_mod.float32), self._bg, self.alpha)

        _, thresh = cv2_mod.threshold(diff, self.diff_threshold, 255, cv2_mod.THRESH_BINARY)
        kernel = np_mod.ones((5, 5), dtype=np_mod.uint8)
        thresh = cv2_mod.dilate(thresh, kernel, iterations=2)

        contours_info = cv2_mod.findContours(
            thresh,
            cv2_mod.RETR_EXTERNAL,
            cv2_mod.CHAIN_APPROX_SIMPLE,
        )
        contours = contours_info[0] if len(contours_info) == 2 else contours_info[1]

        inv_x = float(w) / float(aw)
        inv_y = float(h) / float(ah)
        max_area = float(aw * ah) * 0.45

        raw_boxes: list[tuple[int, int, int, int]] = []
        for contour in contours:
            area = float(cv2_mod.contourArea(contour))
            if area < self.min_contour_area or area > max_area:
                continue
            bx, by, bw, bh = cv2_mod.boundingRect(contour)
            fx1 = max(0, int(round(bx * inv_x)))
            fy1 = max(0, int(round(by * inv_y)))
            fx2 = min(w, int(round((bx + bw) * inv_x)))
            fy2 = min(h, int(round((by + bh) * inv_y)))
            raw_boxes.append((fx1, fy1, fx2, fy2))

        if not raw_boxes:
            return [], []

        merged = _merge_boxes(raw_boxes, margin=40)
        merged.sort(key=lambda b: (b[2] - b[0]) * (b[3] - b[1]), reverse=True)
        top_boxes = merged[: self.max_crops]

        motion_norm = [
            (bx1 / w, by1 / h, bx2 / w, by2 / h) for bx1, by1, bx2, by2 in top_boxes
        ]
        zoom_crops: list[tuple[int, int, int, int]] = []
        for box in top_boxes:
            crop = compute_zoom_crop(w, h, box)
            if crop is not None:
                zoom_crops.append(crop)

        return motion_norm, zoom_crops


def parse_yolo_output(
    raw_output: Any,
    *,
    scale: float,
    pad_x: int,
    pad_y: int,
    img_w: int,
    img_h: int,
    human_threshold: float = 0.55,
    animal_threshold: float = 0.45,
) -> list[tuple[str, str, float, int, int, int, int]]:
    """Parse YOLOv8/YOLO11 ONNX output tensor (1, 84, N) or (1, N, 84) into strict 3-rule boxes."""
    import numpy as np  # type: ignore

    arr = np.asarray(raw_output)
    if arr.ndim == 3:
        arr = arr[0]
    if arr.ndim != 2:
        return []
    # Standard Ultralytics export is (84, N); transpose to (N, 84)
    if arr.shape[0] in (84, 85) and arr.shape[1] > arr.shape[0]:
        arr = arr.T
    if arr.shape[1] < 4 + len(COCO_CLASSES):
        return []

    class_scores = arr[:, 4 : 4 + len(COCO_CLASSES)]
    target_indices = np.asarray(COCO_TARGET_CLASS_IDS, dtype=np.int64)
    target_scores = class_scores[:, target_indices]

    best_local_idx = np.argmax(target_scores, axis=1)
    best_scores = target_scores[np.arange(target_scores.shape[0]), best_local_idx]
    min_thresh = min(human_threshold, animal_threshold)
    keep_mask = best_scores >= min_thresh
    if not np.any(keep_mask):
        return []

    kept_rows = arr[keep_mask]
    kept_scores = best_scores[keep_mask]
    kept_class_ids = target_indices[best_local_idx[keep_mask]]

    candidates: list[tuple[str, str, float, int, int, int, int]] = []
    for idx in range(kept_rows.shape[0]):
        conf = float(kept_scores[idx])
        class_id = int(kept_class_ids[idx])
        raw_label = COCO_CLASSES[class_id]
        category = classify_object_label(raw_label)
        if category is None:
            continue
        needed = human_threshold if category == "HUMAN" else animal_threshold
        if conf < needed:
            continue

        cx, cy, bw, bh = (
            float(kept_rows[idx, 0]),
            float(kept_rows[idx, 1]),
            float(kept_rows[idx, 2]),
            float(kept_rows[idx, 3]),
        )
        bx1 = (cx - bw / 2.0 - pad_x) / scale
        by1 = (cy - bh / 2.0 - pad_y) / scale
        bx2 = (cx + bw / 2.0 - pad_x) / scale
        by2 = (cy + bh / 2.0 - pad_y) / scale

        x1 = max(0, min(img_w - 1, int(round(bx1))))
        y1 = max(0, min(img_h - 1, int(round(by1))))
        x2 = max(0, min(img_w - 1, int(round(bx2))))
        y2 = max(0, min(img_h - 1, int(round(by2))))
        if (x2 - x1) < 12 or (y2 - y1) < 12:
            continue
        candidates.append((category, raw_label, conf, x1, y1, x2, y2))

    return candidates


def _center_inside_norm(
    inner: tuple[float, float, float, float],
    outer: tuple[float, float, float, float],
) -> bool:
    cx = (inner[0] + inner[2]) / 2.0
    cy = (inner[1] + inner[3]) / 2.0
    return outer[0] <= cx <= outer[2] and outer[1] <= cy <= outer[3]


def _iou_norm(
    a: tuple[float, float, float, float],
    b: tuple[float, float, float, float],
) -> float:
    ix1 = max(a[0], b[0])
    iy1 = max(a[1], b[1])
    ix2 = min(a[2], b[2])
    iy2 = min(a[3], b[3])
    iw = max(0.0, ix2 - ix1)
    ih = max(0.0, iy2 - iy1)
    inter = iw * ih
    if inter <= 0.0:
        return 0.0
    area_a = max(0.0, a[2] - a[0]) * max(0.0, a[3] - a[1])
    area_b = max(0.0, b[2] - b[0]) * max(0.0, b[3] - b[1])
    union = area_a + area_b - inter
    return inter / union if union > 0.0 else 0.0


def merge_detection_boxes(
    local_boxes: list[dict[str, Any]],
    eagle_boxes: list[dict[str, Any]],
    *,
    max_boxes: int = 4,
) -> list[dict[str, Any]]:
    """Fuse local YOLOv8n boxes with Gemini Eagle-Eye boxes cleanly.

    Local YOLOv8n exclusively handles HUMAN boxes for smooth real-time tracking
    without duplicate lagging AI boxes; Eagle-Eye contributes ANIMALS/BIRDS.
    """
    filtered_eagle = [
        item for item in eagle_boxes if item.get("category") != "HUMAN"
    ]
    combined = list(local_boxes) + filtered_eagle
    combined.sort(key=lambda item: int(round(float(item.get("confidence", 0)))), reverse=True)
    kept: list[dict[str, Any]] = []
    for cand in combined:
        c_box = (
            float(cand["nx1"]),
            float(cand["ny1"]),
            float(cand["nx2"]),
            float(cand["ny2"]),
        )
        c_cat = cand.get("category")
        if any(
            k.get("category") == c_cat
            and _iou_norm(
                c_box,
                (float(k["nx1"]), float(k["ny1"]), float(k["nx2"]), float(k["ny2"])),
            )
            > 0.45
            for k in kept
        ):
            continue
        kept.append(cand)
        if len(kept) >= max_boxes:
            break
    return kept


def _extract_phone_crops_from_yolo(
    raw_output: Any,
    *,
    scale: float,
    pad_x: int,
    pad_y: int,
    img_w: int,
    img_h: int,
    threshold: float = 0.35,
) -> list[tuple[int, int, int, int]]:
    """Quietly locate cell phone screens (COCO 67) for tight local zoom (never emitted as a class)."""
    import numpy as np  # type: ignore

    arr = np.asarray(raw_output)
    if arr.ndim == 3:
        arr = arr[0]
    if arr.ndim != 2:
        return []
    if arr.shape[0] in (84, 85) and arr.shape[1] > arr.shape[0]:
        arr = arr.T
    if arr.shape[1] < 4 + 68:
        return []
    phone_scores = arr[:, 4 + 67]
    best_idx = int(np.argmax(phone_scores))
    if float(phone_scores[best_idx]) < threshold:
        return []
    cx, cy, bw, bh = (float(arr[best_idx, k]) for k in range(4))
    x1 = max(0, min(img_w - 1, int(round((cx - bw / 2.0 - pad_x) / scale))))
    y1 = max(0, min(img_h - 1, int(round((cy - bh / 2.0 - pad_y) / scale))))
    x2 = max(x1 + 1, min(img_w, int(round((cx + bw / 2.0 - pad_x) / scale))))
    y2 = max(y1 + 1, min(img_h, int(round((cy + bh / 2.0 - pad_y) / scale))))
    if (x2 - x1) < 40 or (y2 - y1) < 40:
        return []
    return [(x1, y1, x2, y2)]


class RealtimeDetector:
    """Runs strict 3-rule YOLOv8n ONNX (or MobileNet-SSD fallback) with 1080p Motion Auto-Zoom."""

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
        self._backend: str = "none"  # "yolo_ort", "yolo_cv2", "mobilenet_cv2"
        self._ort_session: Any = None
        self._ort_input_name: str = ""
        self._yolo_input_size: int = 640
        self._net: Any = None
        self.model_name: str = "Unavailable"
        self.ready = False
        self.status_message = "Initializing detector..."
        self._motion_tracker = MotionZoomTracker(max_crops=1)
        self.last_motion_regions: list[tuple[float, float, float, float]] = []
        self._cycle_count = 0
        self._prev_full_boxes: list[dict[str, Any]] = []
        self._prev_full_ts: float = 0.0
        self._prev_zoom_boxes: list[dict[str, Any]] = []
        self._prev_zoom_ts: float = 0.0
        self._last_phone_crops: list[tuple[int, int, int, int]] = []
        self._last_phone_ts: float = 0.0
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

        # 1. Prefer YOLOv8n ONNX (dramatically better for distant/small birds!)
        onnx_path = self.model_dir / "yolov8n.onnx"
        if onnx_path.is_file():
            # 1a. Fastest on ARM64: onnxruntime CPUExecutionProvider
            try:
                import onnxruntime as ort  # type: ignore

                opts = ort.SessionOptions()
                opts.intra_op_num_threads = 3
                opts.inter_op_num_threads = 1
                opts.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
                session = ort.InferenceSession(
                    str(onnx_path),
                    sess_options=opts,
                    providers=["CPUExecutionProvider"],
                )
                inp = session.get_inputs()[0]
                self._ort_session = session
                self._ort_input_name = inp.name
                shape = inp.shape
                if len(shape) >= 4 and isinstance(shape[2], int) and shape[2] >= 320:
                    self._yolo_input_size = int(shape[2])
                self._backend = "yolo_ort"
                self.model_name = "YOLOv8n-ONNX"
                self.ready = True
                self.status_message = "YOLOv8n ONNX + Motion Zoom active"
                return
            except Exception:
                pass

            # 1b. Fallback: OpenCV DNN ONNX loader
            try:
                self._net = self._cv2.dnn.readNetFromONNX(str(onnx_path))
                self._backend = "yolo_cv2"
                self.model_name = "YOLOv8n-ONNX"
                self.ready = True
                self.status_message = "YOLOv8n OpenCV + Motion Zoom active"
                return
            except Exception:
                pass

        # 2. Fallback: legacy MobileNet-SSD Caffe model (still gets 1080p Motion Auto-Zoom!)
        prototxt = self.model_dir / "MobileNetSSD_deploy.prototxt"
        weights = self.model_dir / "MobileNetSSD_deploy.caffemodel"
        if not prototxt.is_file() or not weights.is_file():
            self.ready = False
            self.status_message = "Model files missing. Run download_detector_model.py."
            return

        try:
            self._net = self._cv2.dnn.readNetFromCaffe(str(prototxt), str(weights))
            self._backend = "mobilenet_cv2"
            self.model_name = "MobileNet-SSD"
            self.ready = True
            self.status_message = "MobileNet-SSD + Motion Zoom active"
        except Exception as exc:
            self.ready = False
            self.status_message = f"Detector load failed: {type(exc).__name__}"

    def _infer_region(
        self,
        img: Any,
        *,
        is_zoom_crop: bool,
    ) -> list[tuple[str, str, float, int, int, int, int]]:
        h, w = img.shape[:2]
        if h <= 0 or w <= 0:
            return []

        if self._backend in ("yolo_ort", "yolo_cv2"):
            size = self._yolo_input_size
            scale = min(float(size) / float(w), float(size) / float(h))
            new_w = max(1, int(round(w * scale)))
            new_h = max(1, int(round(h * scale)))
            pad_x = (size - new_w) // 2
            pad_y = (size - new_h) // 2
            resized = self._cv2.resize(img, (new_w, new_h))
            canvas = self._np.full((size, size, 3), 114, dtype=self._np.uint8)
            canvas[pad_y : pad_y + new_h, pad_x : pad_x + new_w] = resized

            if self._backend == "yolo_ort":
                rgb = self._cv2.cvtColor(canvas, self._cv2.COLOR_BGR2RGB)
                blob = rgb.astype(self._np.float32) / 255.0
                blob = self._np.transpose(blob, (2, 0, 1))[None, ...]
                outputs = self._ort_session.run(None, {self._ort_input_name: blob})
                raw_out = outputs[0]
            else:
                blob = self._cv2.dnn.blobFromImage(
                    canvas, 1.0 / 255.0, (size, size), swapRB=True, crop=False
                )
                self._net.setInput(blob)
                raw_out = self._net.forward()

            if not is_zoom_crop:
                found_phones = _extract_phone_crops_from_yolo(
                    raw_out,
                    scale=scale,
                    pad_x=pad_x,
                    pad_y=pad_y,
                    img_w=w,
                    img_h=h,
                )
                if found_phones:
                    self._last_phone_crops = found_phones
                    self._last_phone_ts = time.monotonic()
                elif (time.monotonic() - getattr(self, "_last_phone_ts", 0.0)) > 1.5:
                    self._last_phone_crops = []

            return parse_yolo_output(
                raw_out,
                scale=scale,
                pad_x=pad_x,
                pad_y=pad_y,
                img_w=w,
                img_h=h,
                human_threshold=0.45,
                animal_threshold=0.22 if is_zoom_crop else 0.25,
            )

        # MobileNet-SSD Caffe fallback
        scale = min(300.0 / w, 300.0 / h)
        new_w = max(1, int(round(w * scale)))
        new_h = max(1, int(round(h * scale)))
        pad_x = (300 - new_w) // 2
        pad_y = (300 - new_h) // 2
        resized = self._cv2.resize(img, (new_w, new_h))
        canvas = self._np.full((300, 300, 3), 127, dtype=self._np.uint8)
        canvas[pad_y : pad_y + new_h, pad_x : pad_x + new_w] = resized

        blob = self._cv2.dnn.blobFromImage(canvas, 0.007843, (300, 300), 127.5)
        self._net.setInput(blob)
        detections = self._net.forward()

        thresh = 0.55 if is_zoom_crop else self.confidence_threshold
        candidates: list[tuple[str, str, float, int, int, int, int]] = []
        for i in range(detections.shape[2]):
            confidence = float(detections[0, 0, i, 2])
            if confidence < thresh:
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
            if (x2 - x1) < 20 or (y2 - y1) < 20:
                continue
            dx = int((x2 - x1) * 0.08)
            dy = int((y2 - y1) * 0.08)
            x1, y1, x2, y2 = x1 + dx, y1 + dy, x2 - dx, y2 - dy
            candidates.append((category, raw_label, confidence, x1, y1, x2, y2))
        return candidates

    def detect_frame(
        self,
        frame: Any,
    ) -> tuple[list[dict[str, Any]], dict[str, Any]]:
        """Run 1080p Motion Auto-Zoom + local AI inference, returning (normalized_boxes, summary)."""
        if not self.ready or self._cv2 is None or self._np is None:
            summary = summarize_detections(
                [],
                detector_ready=False,
                status_message=self.status_message,
                model_name=self.model_name,
            )
            return [], summary

        h, w = frame.shape[:2]
        self._cycle_count += 1
        now_mono = time.monotonic()

        motion_norm, zoom_crops = self._motion_tracker.update(frame, self._cv2, self._np)
        self.last_motion_regions = motion_norm
        motion_active = len(motion_norm) > 0

        # Single-pass alternating schedule (~220ms/update instead of running both back-to-back)
        # Prefer tight phone-screen crop when a phone is in view, else small-object motion crop
        phone_fresh = (
            getattr(self, "_last_phone_crops", [])[:1]
            if (now_mono - getattr(self, "_last_phone_ts", 0.0)) <= 1.5
            else []
        )
        active_zoom_crops = phone_fresh if phone_fresh else zoom_crops[:1]
        run_zoom = bool(active_zoom_crops) and (self._cycle_count % 2 == 1)
        if run_zoom:
            fresh_zoom: list[dict[str, Any]] = []
            for cx1, cy1, cx2, cy2 in active_zoom_crops:
                crop = frame[cy1:cy2, cx1:cx2]
                if crop.size == 0:
                    continue
                for cat, raw_label, conf, rx1, ry1, rx2, ry2 in self._infer_region(
                    crop, is_zoom_crop=True
                ):
                    fresh_zoom.append(
                        {
                            "category": cat,
                            "label": raw_label,
                            "confidence": conf,
                            "nx1": (cx1 + rx1) / float(w),
                            "ny1": (cy1 + ry1) / float(h),
                            "nx2": (cx1 + rx2) / float(w),
                            "ny2": (cy1 + ry2) / float(h),
                            "from_zoom": True,
                        }
                    )
            self._prev_zoom_boxes = fresh_zoom
            self._prev_zoom_ts = now_mono
        else:
            fresh_full: list[dict[str, Any]] = []
            for cat, raw_label, conf, rx1, ry1, rx2, ry2 in self._infer_region(
                frame, is_zoom_crop=False
            ):
                fresh_full.append(
                    {
                        "category": cat,
                        "label": raw_label,
                        "confidence": conf,
                        "nx1": rx1 / float(w),
                        "ny1": ry1 / float(h),
                        "nx2": rx2 / float(w),
                        "ny2": ry2 / float(h),
                        "from_zoom": False,
                    }
                )
            self._prev_full_boxes = fresh_full
            self._prev_full_ts = now_mono

        # Merge current pass with short-lived (<0.55s) previous pass so boxes track snappily
        all_candidates: list[dict[str, Any]] = []
        if (now_mono - self._prev_zoom_ts) <= 0.55:
            all_candidates.extend(self._prev_zoom_boxes)
        if (now_mono - self._prev_full_ts) <= 0.55:
            all_candidates.extend(self._prev_full_boxes)

        # 3. Global IoU NMS across zoom crops + full frame
        all_candidates.sort(key=lambda item: float(item["confidence"]), reverse=True)
        kept: list[dict[str, Any]] = []
        for cand in all_candidates:
            c_box = (cand["nx1"], cand["ny1"], cand["nx2"], cand["ny2"])
            if any(
                _iou_norm(c_box, (k["nx1"], k["ny1"], k["nx2"], k["ny2"])) > 0.45
                for k in kept
            ):
                continue
            kept.append(cand)

        # 4. Suppress noisy animal/bird false positives inside a human box ONLY on legacy MobileNet-SSD.
        # On YOLOv8n, keep ANIMALS/BIRDS inside a human box so held-up test photos & pets are detected!
        human_boxes = (
            [
                (k["nx1"], k["ny1"], k["nx2"], k["ny2"])
                for k in kept
                if k["category"] == "HUMAN"
            ]
            if self._backend == "mobilenet_cv2"
            else []
        )
        clean_boxes: list[dict[str, Any]] = []
        for item in kept:
            box = (item["nx1"], item["ny1"], item["nx2"], item["ny2"])
            if human_boxes and item["category"] == "ANIMALS/BIRDS" and any(
                _center_inside_norm(box, hb) for hb in human_boxes
            ):
                continue
            pct = max(0, min(100, int(round(float(item["confidence"]) * 100))))
            clean_boxes.append({**item, "confidence": pct})

        clean_boxes = clean_boxes[:3]

        raw_objects = [
            {
                "label": item["label"],
                "confidence": item["confidence"],
                "from_zoom": item.get("from_zoom", False),
            }
            for item in clean_boxes
        ]
        summary = summarize_detections(
            raw_objects,
            detector_ready=True,
            status_message=self.status_message,
            model_name=self.model_name,
            capture_resolution=f"{w}x{h}",
            motion_active=motion_active,
            zoom_crops=len(zoom_crops),
        )
        return clean_boxes, summary

    def annotate_frame(
        self,
        frame: Any,
        clean_boxes: list[dict[str, Any]],
        *,
        motion_regions: list[tuple[float, float, float, float]] | None = None,
        field_detected: bool | None = None,
        field_confidence: int = 0,
        field_box_norm: tuple[float, float, float, float] | None = None,
    ) -> Any:
        """Draw normalized detection boxes and subtle Motion Zoom viewfinder onto a copy (<1ms)."""
        if self._cv2 is None:
            return frame

        annotated = frame.copy()
        h, w = annotated.shape[:2]

        # Subtle viewfinder on active motion regions (when no AI box already covers it)
        if motion_regions:
            scan_color = CATEGORY_COLORS_BGR["ZOOM_SCAN"]
            for mnx1, mny1, mnx2, mny2 in motion_regions:
                if any(
                    _iou_norm(
                        (mnx1, mny1, mnx2, mny2),
                        (b["nx1"], b["ny1"], b["nx2"], b["ny2"]),
                    )
                    > 0.25
                    for b in clean_boxes
                ):
                    continue
                x1 = max(0, min(w - 1, int(round(mnx1 * w))))
                y1 = max(0, min(h - 1, int(round(mny1 * h))))
                x2 = max(x1 + 1, min(w - 1, int(round(mnx2 * w))))
                y2 = max(y1 + 1, min(h - 1, int(round(mny2 * h))))
                c = max(8, min(16, (x2 - x1) // 4, (y2 - y1) // 4))
                self._cv2.line(annotated, (x1, y1), (x1 + c, y1), scan_color, 2)
                self._cv2.line(annotated, (x1, y1), (x1, y1 + c), scan_color, 2)
                self._cv2.line(annotated, (x2, y1), (x2 - c, y1), scan_color, 2)
                self._cv2.line(annotated, (x2, y1), (x2, y1 + c), scan_color, 2)
                self._cv2.line(annotated, (x1, y2), (x1 + c, y2), scan_color, 2)
                self._cv2.line(annotated, (x1, y2), (x1, y2 - c), scan_color, 2)
                self._cv2.line(annotated, (x2, y2), (x2 - c, y2), scan_color, 2)
                self._cv2.line(annotated, (x2, y2), (x2, y2 - c), scan_color, 2)

        for item in clean_boxes:
            category = str(item["category"])
            pct = int(item["confidence"])
            from_zoom = bool(item.get("from_zoom", False))
            from_eagle = bool(item.get("from_eagle_eye", False))
            x1 = max(0, min(w - 1, int(round(float(item["nx1"]) * w))))
            y1 = max(0, min(h - 1, int(round(float(item["ny1"]) * h))))
            x2 = max(x1 + 1, min(w - 1, int(round(float(item["nx2"]) * w))))
            y2 = max(y1 + 1, min(h - 1, int(round(float(item["ny2"]) * h))))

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
                text, self._cv2.FONT_HERSHEY_SIMPLEX, 0.50, 1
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
                0.50,
                (255, 255, 255),
                1,
                self._cv2.LINE_AA,
            )

        if field_detected is True and field_box_norm is not None:
            fnx1, fny1, fnx2, fny2 = field_box_norm
            if ((fnx2 - fnx1) * (fny2 - fny1)) < 0.88:
                fx1 = max(0, min(w - 1, int(round(fnx1 * w))))
                fy1 = max(0, min(h - 1, int(round(fny1 * h))))
                fx2 = max(fx1 + 1, min(w - 1, int(round(fnx2 * w))))
                fy2 = max(fy1 + 1, min(h - 1, int(round(fny2 * h))))
                fcolor = CATEGORY_COLORS_BGR["FIELD"]
                self._cv2.rectangle(annotated, (fx1, fy1), (fx2, fy2), fcolor, 1)
                fc = max(10, min(20, (fx2 - fx1) // 5, (fy2 - fy1) // 5))
                self._cv2.line(annotated, (fx1, fy1), (fx1 + fc, fy1), fcolor, 3)
                self._cv2.line(annotated, (fx1, fy1), (fx1, fy1 + fc), fcolor, 3)
                self._cv2.line(annotated, (fx2, fy1), (fx2 - fc, fy1), fcolor, 3)
                self._cv2.line(annotated, (fx2, fy1), (fx2, fy1 + fc), fcolor, 3)
                self._cv2.line(annotated, (fx1, fy2), (fx1 + fc, fy2), fcolor, 3)
                self._cv2.line(annotated, (fx1, fy2), (fx1, fy2 - fc), fcolor, 3)
                self._cv2.line(annotated, (fx2, fy2), (fx2 - fc, fy2), fcolor, 3)
                self._cv2.line(annotated, (fx2, fy2), (fx2, fy2 - fc), fcolor, 3)
                ftext = f"RICE FIELD {field_confidence}%"
                (ftw, fth), _ = self._cv2.getTextSize(
                    ftext, self._cv2.FONT_HERSHEY_SIMPLEX, 0.50, 1
                )
                flabel_y = max(fth + 8, fy1)
                self._cv2.rectangle(
                    annotated,
                    (fx1, flabel_y - fth - 8),
                    (fx1 + ftw + 10, flabel_y),
                    fcolor,
                    -1,
                )
                self._cv2.putText(
                    annotated,
                    ftext,
                    (fx1 + 5, flabel_y - 4),
                    self._cv2.FONT_HERSHEY_SIMPLEX,
                    0.50,
                    (255, 255, 255),
                    1,
                    self._cv2.LINE_AA,
                )

        if not clean_boxes:
            if field_detected is False:
                banner = "INDOOR / NO FIELD"
                color = (95, 105, 110)
            elif field_detected is True:
                banner = f"RICE FIELD {field_confidence}%"
                color = CATEGORY_COLORS_BGR["FIELD"]
            else:
                banner = "FIELD 100% | ZOOM SCAN" if motion_regions else "FIELD 100%"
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
        if not self.ready or self._cv2 is None or self._np is None:
            summary = summarize_detections(
                [],
                detector_ready=False,
                status_message=self.status_message,
                model_name=self.model_name,
            )
            return jpeg_bytes, summary

        arr = self._np.frombuffer(jpeg_bytes, dtype=self._np.uint8)
        frame = self._cv2.imdecode(arr, self._cv2.IMREAD_COLOR)
        if frame is None:
            summary = summarize_detections(
                [],
                detector_ready=True,
                status_message="Frame decode skipped",
                model_name=self.model_name,
            )
            return jpeg_bytes, summary

        clean_boxes, summary = self.detect_frame(frame)
        annotated = self.annotate_frame(
            frame,
            clean_boxes,
            motion_regions=self.last_motion_regions,
        )
        ok, encoded = self._cv2.imencode(
            ".jpg",
            annotated,
            [int(self._cv2.IMWRITE_JPEG_QUALITY), quality],
        )
        return (encoded.tobytes() if ok else jpeg_bytes), summary
