"""Smart auto-active Gemini 3.1 Flash-Lite Eagle-Eye detector for distant birds & test photos.

Runs on a separate model quota bucket (gemini-3.1-flash-lite, 500 RPD) from Crop Health
(gemini-3.5-flash-lite), writes 0 bytes to Firestore, and degrades gracefully to local YOLOv8n.
"""

from __future__ import annotations

import base64
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import time
from typing import Any

VIEWER_HEARTBEAT_PATH = Path("/dev/shm/scarecrow_viewer_active")

DEFAULT_EAGLE_EYE_MODEL = "gemini-3.1-flash-lite"
DEFAULT_DAILY_LIMIT = 480
DEFAULT_VIEWER_INTERVAL_SEC = 5.0
DEFAULT_MOTION_ONLY_INTERVAL_SEC = 12.0

EAGLE_EYE_PROMPT = (
    "You are a strict rice-field scarecrow vision detector. "
    "Analyze the image and return JSON with:\n"
    "1) 'field_detected' (boolean) and 'field_confidence' (0-100) and 'field_box_2d' ([ymin, xmin, ymax, xmax] 0-1000): "
    "Set field_detected=true ONLY if a real rice field / rice crop OR a printed photo / phone screen clearly showing a rice field or rice plants is visible. "
    "Set field_detected=false and field_confidence=0 if the image only shows an indoor room, walls, doors, curtains, towels, clothes, desks, or unrelated scenery.\n"
    "2) 'detections': detect ONLY two target categories:\n"
    "   - 'HUMAN': real people or visible human hands/arms/bodies.\n"
    "   - 'ANIMALS/BIRDS': photorealistic birds or animals (live or in a realistic photo/phone screen), "
    "such as parrots, sparrows/maya, chickens, dogs, cats, cows, goats, or rats.\n"
    "STRICTLY IGNORE cartoon stickers, anime decals, logos, drawings, clothing prints, bags, towels, walls, furniture, and empty phones. "
    "Return at most ONE best HUMAN box and ONE best ANIMALS/BIRDS box in detections."
)

EAGLE_EYE_SCHEMA: dict[str, Any] = {
    "type": "object",
    "properties": {
        "field_detected": {"type": "boolean"},
        "field_confidence": {"type": "integer"},
        "field_box_2d": {
            "type": "array",
            "items": {"type": "integer"},
        },
        "detections": {
            "type": "array",
            "items": {
                "type": "object",
                "properties": {
                    "category": {
                        "type": "string",
                        "enum": ["HUMAN", "ANIMALS/BIRDS"],
                    },
                    "label": {"type": "string"},
                    "confidence": {"type": "integer"},
                    "box_2d": {
                        "type": "array",
                        "items": {"type": "integer"},
                    },
                },
                "required": ["category", "label", "confidence", "box_2d"],
            },
        },
    },
    "required": ["field_detected", "field_confidence", "detections"],
}


def load_env_map(env_path: Path) -> dict[str, str]:
    """Read key=value pairs from a .env file combined with os.environ (never logs values)."""
    merged = dict(os.environ)
    if not env_path.is_file():
        return merged
    try:
        for raw_line in env_path.read_text(encoding="utf-8").splitlines():
            line = raw_line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            key, val = line.split("=", 1)
            key = key.strip()
            val = val.strip().strip('"').strip("'")
            if key and key not in merged:
                merged[key] = val
    except OSError:
        pass
    return merged


def touch_viewer_active(path: Path = VIEWER_HEARTBEAT_PATH) -> None:
    """Update a tiny RAM heartbeat file whenever a live viewer is watching."""
    try:
        if path.parent.is_dir():
            path.touch(exist_ok=True)
            os.utime(path, None)
    except OSError:
        pass


def is_viewer_active(
    max_age_sec: float = 12.0,
    path: Path = VIEWER_HEARTBEAT_PATH,
) -> bool:
    """Return True if a live camera viewer touched the RAM heartbeat recently."""
    try:
        if not path.is_file():
            return False
        return (time.time() - path.stat().st_mtime) <= max_age_sec
    except OSError:
        return False


def _strip_json_fences(text: str) -> str:
    cleaned = text.strip()
    if cleaned.startswith("```"):
        lines = cleaned.splitlines()
        if lines and lines[0].startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].strip().startswith("```"):
            lines = lines[:-1]
        cleaned = "\n".join(lines).strip()
    return cleaned


def parse_eagle_eye_full_response(raw_text: str) -> dict[str, Any]:
    """Parse Gemini Eagle-Eye JSON into detections + strict real/printed rice-field flag."""
    empty: dict[str, Any] = {
        "detections": [],
        "field_detected": False,
        "field_confidence": 0,
        "field_box_norm": None,
    }
    if not raw_text or not raw_text.strip():
        return empty
    try:
        payload = json.loads(_strip_json_fences(raw_text))
    except (json.JSONDecodeError, TypeError, ValueError):
        return empty

    if not isinstance(payload, dict):
        return empty

    raw_field_det = bool(payload.get("field_detected", False))
    try:
        raw_field_conf = int(round(float(payload.get("field_confidence", 0))))
    except (TypeError, ValueError):
        raw_field_conf = 0
    raw_field_conf = max(0, min(100, raw_field_conf))
    field_detected = raw_field_det and raw_field_conf >= 60
    field_confidence = raw_field_conf if field_detected else 0

    field_box_norm: tuple[float, float, float, float] | None = None
    if field_detected:
        fbox = payload.get("field_box_2d")
        if isinstance(fbox, (list, tuple)) and len(fbox) == 4:
            try:
                fymin, fxmin, fymax, fxmax = (float(v) for v in fbox)
                fnx1 = max(0.0, min(1.0, fxmin / 1000.0))
                fny1 = max(0.0, min(1.0, fymin / 1000.0))
                fnx2 = max(0.0, min(1.0, fxmax / 1000.0))
                fny2 = max(0.0, min(1.0, fymax / 1000.0))
                if (fnx2 - fnx1) >= 0.05 and (fny2 - fny1) >= 0.05:
                    field_box_norm = (fnx1, fny1, fnx2, fny2)
            except (TypeError, ValueError):
                field_box_norm = None

    items = payload.get("detections")
    if not isinstance(items, list):
        items = []

    results: list[dict[str, Any]] = []
    for item in items:
        if not isinstance(item, dict):
            continue
        raw_cat = str(item.get("category", "")).strip().upper()
        if raw_cat == "HUMAN":
            category = "HUMAN"
        elif raw_cat in ("ANIMALS/BIRDS", "BIRD", "ANIMAL"):
            category = "ANIMALS/BIRDS"
        else:
            continue

        try:
            conf = int(round(float(item.get("confidence", 0))))
        except (TypeError, ValueError):
            continue
        conf = max(0, min(100, conf))
        if conf < 55:
            continue

        box = item.get("box_2d")
        if not isinstance(box, (list, tuple)) or len(box) != 4:
            continue
        try:
            ymin, xmin, ymax, xmax = (float(v) for v in box)
        except (TypeError, ValueError):
            continue

        # Normalize from 0..1000 into 0.0..1.0
        nx1 = max(0.0, min(1.0, xmin / 1000.0))
        ny1 = max(0.0, min(1.0, ymin / 1000.0))
        nx2 = max(0.0, min(1.0, xmax / 1000.0))
        ny2 = max(0.0, min(1.0, ymax / 1000.0))
        if (nx2 - nx1) < 0.01 or (ny2 - ny1) < 0.01:
            continue

        raw_label = str(item.get("label", "")).strip().lower()
        if not raw_label:
            raw_label = "person" if category == "HUMAN" else "bird"
        mapped_label = "person" if category == "HUMAN" else "bird"
        if category == "ANIMALS/BIRDS" and raw_label in (
            "bird",
            "cat",
            "dog",
            "cow",
            "horse",
            "sheep",
            "bear",
            "elephant",
            "zebra",
            "giraffe",
        ):
            mapped_label = raw_label

        results.append(
            {
                "category": category,
                "label": mapped_label,
                "confidence": conf,
                "nx1": nx1,
                "ny1": ny1,
                "nx2": nx2,
                "ny2": ny2,
                "from_zoom": False,
                "from_eagle_eye": True,
            }
        )

    results.sort(key=lambda obj: int(obj["confidence"]), reverse=True)
    deduped: list[dict[str, Any]] = []
    seen_cats: set[str] = set()
    for item in results:
        cat = str(item["category"])
        if cat in seen_cats:
            continue
        seen_cats.add(cat)
        deduped.append(item)

    return {
        "detections": deduped,
        "field_detected": field_detected,
        "field_confidence": field_confidence,
        "field_box_norm": field_box_norm,
    }


def parse_eagle_eye_response(raw_text: str) -> list[dict[str, Any]]:
    """Parse and strictly validate Gemini Eagle-Eye JSON into normalized 3-rule boxes."""
    return parse_eagle_eye_full_response(raw_text)["detections"]


def frame_changed_significantly(
    prev_thumb: Any,
    curr_thumb: Any,
    *,
    min_mean_diff: float = 3.5,
    min_p90_diff: float = 12.0,
) -> bool:
    """Return True if the 64x36 grayscale thumbnail changed globally or in a local 10%+ region."""
    if prev_thumb is None or curr_thumb is None:
        return True
    try:
        import numpy as np  # type: ignore

        diff = np.abs(
            curr_thumb.astype(np.float32) - prev_thumb.astype(np.float32)
        )
        return (
            float(np.mean(diff)) >= min_mean_diff
            or float(np.percentile(diff, 90)) >= min_p90_diff
        )
    except Exception:
        return True


class GeminiEagleEyeDetector:
    """Smart auto-active Gemini 3.1 Flash-Lite bounding-box detector with daily cap & backoff."""

    def __init__(
        self,
        *,
        api_key: str,
        model: str = DEFAULT_EAGLE_EYE_MODEL,
        daily_limit: int = DEFAULT_DAILY_LIMIT,
        viewer_interval_sec: float = DEFAULT_VIEWER_INTERVAL_SEC,
        motion_interval_sec: float = DEFAULT_MOTION_ONLY_INTERVAL_SEC,
        client: Any | None = None,
    ) -> None:
        self.model = model.strip() or DEFAULT_EAGLE_EYE_MODEL
        self.daily_limit = max(1, int(daily_limit))
        self.viewer_interval_sec = max(2.0, float(viewer_interval_sec))
        self.motion_interval_sec = max(4.0, float(motion_interval_sec))
        self._client = client
        self.enabled = False
        self.status_message = "Disabled (missing API key)"
        self._utc_day = datetime.now(timezone.utc).date()
        self.calls_today = 0
        self.last_call_mono = 0.0
        self.backoff_until_mono = 0.0

        if not api_key and client is None:
            return

        if self._client is None:
            try:
                from google import genai  # type: ignore

                self._client = genai.Client(api_key=api_key)
            except Exception as exc:
                self.status_message = f"google-genai unavailable ({type(exc).__name__})"
                return

        self.enabled = True
        self.status_message = f"{self.model} ready ({self.daily_limit}/day)"

    @classmethod
    def from_project_root(cls, project_root: Path) -> "GeminiEagleEyeDetector":
        env = load_env_map(project_root / ".env")
        api_key = (
            env.get("GEMINI_EAGLE_EYE_API_KEY") or env.get("GEMINI_API_KEY") or ""
        ).strip()
        model = (env.get("GEMINI_EAGLE_EYE_MODEL") or DEFAULT_EAGLE_EYE_MODEL).strip()
        try:
            daily_limit = int(env.get("GEMINI_EAGLE_EYE_DAILY_LIMIT", str(DEFAULT_DAILY_LIMIT)))
        except ValueError:
            daily_limit = DEFAULT_DAILY_LIMIT
        try:
            interval = float(
                env.get("GEMINI_EAGLE_EYE_INTERVAL_SEC", str(DEFAULT_VIEWER_INTERVAL_SEC))
            )
        except ValueError:
            interval = DEFAULT_VIEWER_INTERVAL_SEC
        return cls(
            api_key=api_key,
            model=model,
            daily_limit=daily_limit,
            viewer_interval_sec=interval,
        )

    def _roll_day_if_needed(self, now_utc: datetime) -> None:
        today = now_utc.date()
        if today != self._utc_day:
            self._utc_day = today
            self.calls_today = 0
            self.backoff_until_mono = 0.0

    def should_run(
        self,
        *,
        viewer_active: bool,
        motion_active: bool,
        local_has_animal: bool = False,
        scene_changed: bool = True,
        now_mono: float | None = None,
        now_utc: datetime | None = None,
    ) -> bool:
        if not self.enabled:
            return False
        if local_has_animal or not scene_changed:
            return False
        now_u = now_utc or datetime.now(timezone.utc)
        self._roll_day_if_needed(now_u)
        if self.calls_today >= self.daily_limit:
            return False
        now_m = time.monotonic() if now_mono is None else now_mono
        if now_m < self.backoff_until_mono:
            return False
        if not viewer_active and not motion_active:
            return False
        required_gap = (
            self.viewer_interval_sec if viewer_active else self.motion_interval_sec
        )
        if self.last_call_mono > 0.0 and (now_m - self.last_call_mono) < required_gap:
            return False
        return True

    def detect_jpeg_full(self, jpeg_bytes: bytes) -> dict[str, Any]:
        """Run one Gemini Eagle-Eye call returning detections + rice-field status (never raises)."""
        empty: dict[str, Any] = {
            "detections": [],
            "field_detected": False,
            "field_confidence": 0,
            "field_box_norm": None,
        }
        if not self.enabled or self._client is None or not jpeg_bytes:
            return empty
        now_m = time.monotonic()
        self._roll_day_if_needed(datetime.now(timezone.utc))
        self.last_call_mono = now_m
        self.calls_today += 1

        try:
            raw_text = ""
            if hasattr(self._client, "interactions"):
                interaction = self._client.interactions.create(
                    model=self.model,
                    store=False,
                    input=[
                        {"type": "text", "text": EAGLE_EYE_PROMPT},
                        {
                            "type": "image",
                            "data": base64.b64encode(jpeg_bytes).decode("ascii"),
                            "mime_type": "image/jpeg",
                        },
                    ],
                    response_format={
                        "type": "text",
                        "mime_type": "application/json",
                        "schema": EAGLE_EYE_SCHEMA,
                    },
                )
                raw_text = getattr(interaction, "output_text", "") or ""
            else:
                from google.genai import types  # type: ignore

                response = self._client.models.generate_content(
                    model=self.model,
                    contents=[
                        EAGLE_EYE_PROMPT,
                        types.Part.from_bytes(data=jpeg_bytes, mime_type="image/jpeg"),
                    ],
                    config=types.GenerateContentConfig(
                        response_mime_type="application/json",
                        response_json_schema=EAGLE_EYE_SCHEMA,
                    ),
                )
                raw_text = getattr(response, "text", "") or ""
            return parse_eagle_eye_full_response(raw_text)
        except Exception as exc:
            msg = str(exc).lower()
            status = getattr(exc, "status_code", None) or getattr(exc, "code", None)
            if status == 429 or "quota" in msg or "resource exhausted" in msg:
                self.backoff_until_mono = time.monotonic() + (
                    600.0 if "day" in msg or "daily" in msg else 60.0
                )
            else:
                self.backoff_until_mono = time.monotonic() + 6.0
            print(
                f"Eagle-Eye ({self.model}) transient backoff: {type(exc).__name__}",
                flush=True,
            )
            return empty

    def detect_jpeg(self, jpeg_bytes: bytes) -> list[dict[str, Any]]:
        """Run one Gemini Eagle-Eye detection call on a resized JPEG frame (never raises)."""
        return self.detect_jpeg_full(jpeg_bytes)["detections"]
