"""Capture continuous low-latency USB webcam frames into RAM and publish camera health."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import threading
import time
from typing import Any
import uuid

from services.detector import (
    RealtimeDetector,
    merge_detection_boxes,
    summarize_detections,
)
from services.eagle_eye import (
    GeminiEagleEyeDetector,
    frame_changed_significantly,
    is_viewer_active,
)


def atomic_write_bytes(path: Path, data: bytes, mode: int = 0o644) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_bytes(data)
    os.chmod(temporary, mode)
    temporary.replace(path)


def atomic_write_json(path: Path, payload: dict[str, Any], mode: int = 0o644) -> None:
    encoded = json.dumps(payload, indent=2, ensure_ascii=False).encode("utf-8")
    atomic_write_bytes(path, encoded, mode=mode)


def default_frame_path(live_dir: Path) -> Path:
    shm = Path("/dev/shm")
    if shm.is_dir() and os.access(shm, os.W_OK):
        return shm / "scarecrow_live.jpg"
    return live_dir / "camera" / "live.jpg"


def update_camera_telemetry(
    telemetry_path: Path,
    *,
    camera_online: bool,
    device: str,
    now: datetime | None = None,
) -> dict[str, Any]:
    """Merge camera_online heartbeat into live/telemetry.json without erasing other sensors."""
    existing: dict[str, Any] = {}
    if telemetry_path.exists():
        try:
            loaded = json.loads(telemetry_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                existing = loaded
        except (OSError, json.JSONDecodeError):
            existing = {}

    configured = existing.get("configured_components")
    if isinstance(configured, list):
        components = [str(item) for item in configured]
    else:
        components = []
    if "camera_online" not in components:
        components.append("camera_online")

    timestamp = (now or datetime.now(timezone.utc)).isoformat()
    existing["camera_online"] = bool(camera_online)
    existing["camera_device"] = device
    existing["configured_components"] = components
    existing["readings_at"] = timestamp
    atomic_write_json(telemetry_path, existing, mode=0o644)
    return existing


class PersistentFfmpegReader:
    """Streams continuous MJPEG frames from a single persistent ffmpeg process."""

    def __init__(
        self,
        device: str,
        width: int,
        height: int,
        fps: int,
        quality: int,
    ) -> None:
        self.device = device
        self.width = width
        self.height = height
        self.fps = fps
        self.quality = quality
        self._proc: subprocess.Popen[bytes] | None = None
        self._buf = bytearray()

    def _ensure_started(self) -> bool:
        if self._proc is not None and self._proc.poll() is None:
            return True
        self.close()
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            return False
        qscale = max(2, min(31, int(round(31 - (self.quality / 100.0) * 29))))
        command = [
            ffmpeg,
            "-hide_banner",
            "-loglevel",
            "error",
            "-fflags",
            "nobuffer",
            "-flags",
            "low_delay",
            "-f",
            "v4l2",
            "-video_size",
            f"{self.width}x{self.height}",
            "-i",
            self.device,
            "-f",
            "mjpeg",
            "-q:v",
            str(qscale),
            "pipe:1",
        ]
        try:
            self._proc = subprocess.Popen(
                command,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                bufsize=0,
            )
            self._buf.clear()
            return True
        except OSError:
            self._proc = None
            return False

    def read_jpeg(self) -> bytes | None:
        if not self._ensure_started() or self._proc is None or self._proc.stdout is None:
            return None
        stream = self._proc.stdout
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            # Always keep the NEWEST complete JPEG frame and discard stale backlog.
            latest_frame: bytes | None = None
            while True:
                soi = self._buf.find(b"\xff\xd8")
                if soi == -1:
                    self._buf.clear()
                    break
                eoi = self._buf.find(b"\xff\xd9", soi + 2)
                if eoi == -1:
                    if soi > 0:
                        del self._buf[:soi]
                    break
                latest_frame = bytes(self._buf[soi : eoi + 2])
                del self._buf[: eoi + 2]
            if latest_frame is not None:
                return latest_frame
            chunk = stream.read(4096)
            if not chunk:
                self.close()
                return None
            self._buf.extend(chunk)
            if len(self._buf) > 2 * 1024 * 1024:
                self._buf.clear()
        self.close()
        return None

    def close(self) -> None:
        if self._proc is not None:
            try:
                self._proc.terminate()
                self._proc.wait(timeout=1.5)
            except Exception:
                try:
                    self._proc.kill()
                except Exception:
                    pass
            self._proc = None
        self._buf.clear()


class UsbCameraReader:
    """Reads continuous low-latency JPEG frames via OpenCV or persistent ffmpeg."""

    def __init__(
        self,
        device: str,
        width: int,
        height: int,
        fps: int,
        quality: int,
    ) -> None:
        self.device = device
        self.width = width
        self.height = height
        self.fps = fps
        self.quality = quality
        self._cv2: Any = None
        self._cap: Any = None
        self._ffmpeg = PersistentFfmpegReader(device, width, height, fps, quality)
        try:
            import cv2  # type: ignore

            self._cv2 = cv2
        except ImportError:
            self._cv2 = None

    def _ensure_open(self) -> bool:
        if self._cv2 is None:
            return False
        if self._cap is not None and self._cap.isOpened():
            return True
        self.close()
        target: Any = self.device
        if self.device.startswith("/dev/video") and self.device[10:].isdigit():
            target = int(self.device[10:])
        cap = self._cv2.VideoCapture(target, self._cv2.CAP_V4L2)
        if not cap.isOpened():
            cap.release()
            return False
        cap.set(self._cv2.CAP_PROP_FOURCC, self._cv2.VideoWriter_fourcc(*"MJPG"))
        cap.set(self._cv2.CAP_PROP_FRAME_WIDTH, self.width)
        cap.set(self._cv2.CAP_PROP_FRAME_HEIGHT, self.height)
        cap.set(self._cv2.CAP_PROP_FPS, self.fps)
        cap.set(self._cv2.CAP_PROP_BUFFERSIZE, 1)
        self._cap = cap
        return True

    def resize_for_preview(self, frame: Any, preview_width: int, preview_height: int) -> Any:
        if self._cv2 is None or frame is None:
            return frame
        h, w = frame.shape[:2]
        if w <= preview_width and h <= preview_height:
            return frame
        scale = min(float(preview_width) / float(w), float(preview_height) / float(h))
        new_w = max(2, int(round(w * scale)))
        new_h = max(2, int(round(h * scale)))
        return self._cv2.resize(frame, (new_w, new_h), interpolation=self._cv2.INTER_LINEAR)

    def read_bgr(self) -> Any | None:
        if self._cv2 is None:
            return None
        if not self._ensure_open():
            return None
        ok, frame = self._cap.read()
        if not ok or frame is None:
            self.close()
            return None
        return frame

    def encode_bgr(self, frame: Any) -> bytes | None:
        if self._cv2 is None:
            return None
        encoded_ok, buffer = self._cv2.imencode(
            ".jpg",
            frame,
            [int(self._cv2.IMWRITE_JPEG_QUALITY), self.quality],
        )
        if not encoded_ok:
            return None
        return buffer.tobytes()

    def read_jpeg(self) -> bytes | None:
        if self._cv2 is not None:
            frame = self.read_bgr()
            if frame is None:
                return None
            return self.encode_bgr(frame)
        return self._ffmpeg.read_jpeg()

    def close(self) -> None:
        if self._cap is not None:
            try:
                self._cap.release()
            except Exception:
                pass
            self._cap = None
        self._ffmpeg.close()


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Continuously capture low-latency USB webcam frames for Smart Scarecrow."
    )
    parser.add_argument("--device", default=os.getenv("CAMERA_DEVICE", "/dev/video0"))
    parser.add_argument("--live-dir", type=Path, default=Path("live"))
    parser.add_argument("--frame-path", type=Path, default=None)
    parser.add_argument("--width", type=int, default=1920)
    parser.add_argument("--height", type=int, default=1080)
    parser.add_argument("--preview-width", type=int, default=854)
    parser.add_argument("--preview-height", type=int, default=480)
    parser.add_argument("--fps", type=int, default=15)
    parser.add_argument("--quality", type=int, default=68)
    parser.add_argument("--heartbeat-seconds", type=float, default=5.0)
    parser.add_argument("--model-dir", type=Path, default=Path("models"))
    parser.add_argument("--capture-dir", type=Path, default=Path("test_images"))
    parser.add_argument("--auto-capture-cooldown", type=float, default=8.0)
    parser.add_argument("--no-detect", action="store_true")
    parser.add_argument("--once", action="store_true")
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    live_dir = args.live_dir.expanduser().resolve()
    capture_dir = args.capture_dir.expanduser().resolve()
    frame_path = (
        args.frame_path.expanduser().resolve()
        if args.frame_path is not None
        else default_frame_path(live_dir)
    )
    raw_frame_path = frame_path.with_name("scarecrow_raw.jpg")
    telemetry_path = live_dir / "telemetry.json"
    detections_path = live_dir / "camera" / "detections.json"
    reader = UsbCameraReader(
        args.device,
        args.width,
        args.height,
        max(1, args.fps),
        args.quality,
    )
    detector = (
        None
        if args.no_detect
        else RealtimeDetector(args.model_dir.expanduser().resolve())
    )
    eagle_eye = (
        None
        if args.no_detect
        else GeminiEagleEyeDetector.from_project_root(Path(__file__).resolve().parent)
    )
    min_write_period = 1.0 / max(1, args.fps)

    last_write = 0.0
    last_raw_write = 0.0
    last_detection_write = 0.0
    last_heartbeat = 0.0
    last_online: bool | None = None
    detector_state = (
        "disabled"
        if detector is None
        else f"ready ({detector.status_message}, async ~3-5 Hz)"
        if detector.ready
        else f"standby ({detector.status_message})"
    )
    eagle_state = (
        "disabled"
        if eagle_eye is None
        else f"ready ({eagle_eye.status_message})"
        if eagle_eye.enabled
        else f"standby ({eagle_eye.status_message})"
    )
    print(
        f"Smart Scarecrow USB camera daemon started: device={args.device} fps={args.fps} "
        f"detector={detector_state} eagle_eye={eagle_state} -> {frame_path}",
        flush=True,
    )

    shared_lock = threading.Lock()
    stop_event = threading.Event()
    latest_bgr: dict[str, Any] = {"frame": None}
    cached_boxes: list[dict[str, Any]] = []
    cached_local_boxes: list[dict[str, Any]] = []
    cached_eagle_boxes: list[dict[str, Any]] = []
    cached_eagle_ts: dict[str, float] = {"ts": 0.0}
    field_state: dict[str, Any] = {
        "detected": False if (eagle_eye is not None and eagle_eye.enabled) else None,
        "confidence": 0,
        "box_norm": None,
        "auto_captured_ts": 0.0,
    }
    cached_motion: list[tuple[float, float, float, float]] = []
    latest_meta: dict[str, Any] = {
        "motion_active": False,
        "zoom_crops": 0,
        "capture_resolution": f"{args.width}x{args.height}",
    }
    worker_thread: threading.Thread | None = None
    eagle_thread: threading.Thread | None = None

    def _publish_fused_detections() -> None:
        now_m = time.monotonic()
        with shared_lock:
            local_snap = list(cached_local_boxes)
            eagle_fresh = (
                list(cached_eagle_boxes)
                if (now_m - cached_eagle_ts["ts"]) <= 4.5
                else []
            )
            eagle_active_now = bool(
                eagle_eye is not None
                and eagle_eye.enabled
                and (now_m - cached_eagle_ts["ts"]) <= 4.5
                and cached_eagle_ts["ts"] > 0.0
            )
            meta_snap = dict(latest_meta)
            field_det = field_state["detected"]
            field_conf = int(field_state["confidence"])
            auto_cap_recent = (now_m - float(field_state["auto_captured_ts"])) <= 10.0
            fused = merge_detection_boxes(local_snap, eagle_fresh)
            cached_boxes[:] = fused

        raw_objects = [
            {
                "label": item["label"],
                "confidence": item["confidence"],
                "from_zoom": item.get("from_zoom", False),
                "from_eagle_eye": item.get("from_eagle_eye", False),
            }
            for item in fused
        ]
        summary = summarize_detections(
            raw_objects,
            detector_ready=True,
            status_message=(
                f"{detector.status_message} + Eagle-Eye"
                if eagle_active_now and detector is not None
                else (detector.status_message if detector is not None else "Active")
            ),
            model_name=detector.model_name if detector is not None else None,
            capture_resolution=str(meta_snap.get("capture_resolution", "")),
            motion_active=bool(meta_snap.get("motion_active", False)),
            zoom_crops=int(meta_snap.get("zoom_crops", 0)),
            eagle_eye_active=eagle_active_now,
            eagle_eye_model=(
                eagle_eye.model if eagle_eye is not None and eagle_eye.enabled else None
            ),
            eagle_eye_calls_today=(
                eagle_eye.calls_today
                if eagle_eye is not None and eagle_eye.enabled
                else None
            ),
            field_detected=field_det,
            field_confidence=field_conf,
            auto_captured=auto_cap_recent if field_det is not None else None,
        )
        atomic_write_json(detections_path, summary, mode=0o644)

    if detector is not None and detector.ready and reader._cv2 is not None and not args.once:
        def _detector_worker() -> None:
            while not stop_event.is_set():
                with shared_lock:
                    frame_ref = latest_bgr["frame"]
                if frame_ref is None:
                    stop_event.wait(0.05)
                    continue
                wait_s = 0.08
                try:
                    frame_copy = frame_ref.copy()
                    boxes, summary = detector.detect_frame(frame_copy)
                    motion_regions = list(detector.last_motion_regions)
                    with shared_lock:
                        cached_local_boxes[:] = boxes
                        cached_motion[:] = motion_regions
                        # Drop stale Gemini boxes immediately when movement occurs so they never float in mid-air
                        if (
                            summary.get("motion_active")
                            and cached_eagle_boxes
                            and (time.monotonic() - cached_eagle_ts["ts"]) > 1.2
                        ):
                            cached_eagle_boxes.clear()
                        latest_meta["motion_active"] = bool(
                            summary.get("motion_active", False)
                        )
                        latest_meta["zoom_crops"] = int(summary.get("zoom_crops", 0))
                        if summary.get("capture_resolution"):
                            latest_meta["capture_resolution"] = summary[
                                "capture_resolution"
                            ]
                    _publish_fused_detections()
                    if summary.get("motion_active"):
                        wait_s = 0.04
                except Exception:
                    pass
                stop_event.wait(wait_s)

        worker_thread = threading.Thread(
            target=_detector_worker,
            name="scarecrow-detector",
            daemon=True,
        )
        worker_thread.start()

    if eagle_eye is not None and eagle_eye.enabled and reader._cv2 is not None and not args.once:
        def _eagle_eye_worker() -> None:
            last_eagle_thumb: Any = None
            last_captured_thumb: Any = None
            last_auto_capture_mono = 0.0
            was_moving = False
            needs_settle_scan = False
            while not stop_event.is_set():
                with shared_lock:
                    frame_ref = latest_bgr["frame"]
                    motion_flag = bool(latest_meta.get("motion_active", False))
                    local_has_animal = any(
                        b.get("category") == "ANIMALS/BIRDS"
                        for b in cached_local_boxes
                    )
                viewer_flag = is_viewer_active()
                if motion_flag:
                    was_moving = True
                elif was_moving:
                    # Hand/paper just stopped moving -> force a crisp settled scan!
                    was_moving = False
                    needs_settle_scan = True

                if frame_ref is not None:
                    try:
                        frame_copy = frame_ref.copy()
                        small = reader._cv2.resize(frame_copy, (64, 36))
                        curr_thumb = reader._cv2.cvtColor(
                            small, reader._cv2.COLOR_BGR2GRAY
                        )
                        scene_changed = needs_settle_scan or frame_changed_significantly(
                            last_eagle_thumb, curr_thumb
                        )
                        if eagle_eye.should_run(
                            viewer_active=viewer_flag,
                            motion_active=motion_flag or needs_settle_scan,
                            local_has_animal=False if viewer_flag else local_has_animal,
                            scene_changed=scene_changed,
                        ):
                            resized = reader.resize_for_preview(frame_copy, 1024, 576)
                            ok_enc, buf = reader._cv2.imencode(
                                ".jpg",
                                resized,
                                [int(reader._cv2.IMWRITE_JPEG_QUALITY), 78],
                            )
                            if ok_enc:
                                last_eagle_thumb = curr_thumb
                                needs_settle_scan = False
                                result = eagle_eye.detect_jpeg_full(buf.tobytes())
                                now_m = time.monotonic()
                                field_det = bool(result.get("field_detected", False))
                                field_conf = int(result.get("field_confidence", 0))
                                field_box = result.get("field_box_norm")
                                with shared_lock:
                                    cached_eagle_boxes[:] = list(result.get("detections", []))
                                    cached_eagle_ts["ts"] = now_m
                                    field_state["detected"] = field_det
                                    field_state["confidence"] = field_conf
                                    field_state["box_norm"] = field_box

                                if not field_det:
                                    # Paper lowered / back to room -> immediately ready for next photo!
                                    last_captured_thumb = None

                                # Option B: Auto-capture newly flashed real/printed rice-field photo for 1st API
                                if (
                                    field_det
                                    and field_conf >= 65
                                    and (now_m - last_auto_capture_mono) >= args.auto_capture_cooldown
                                    and frame_changed_significantly(
                                        last_captured_thumb,
                                        curr_thumb,
                                        min_mean_diff=4.5,
                                        min_p90_diff=14.0,
                                    )
                                ):
                                    save_img = frame_copy
                                    fh, fw = frame_copy.shape[:2]
                                    if field_box is not None:
                                        fnx1, fny1, fnx2, fny2 = field_box
                                        if ((fnx2 - fnx1) * (fny2 - fny1)) < 0.85:
                                            pad_x = int(round((fnx2 - fnx1) * fw * 0.08))
                                            pad_y = int(round((fny2 - fny1) * fh * 0.08))
                                            cx1 = max(0, int(round(fnx1 * fw)) - pad_x)
                                            cy1 = max(0, int(round(fny1 * fh)) - pad_y)
                                            cx2 = min(fw, int(round(fnx2 * fw)) + pad_x)
                                            cy2 = min(fh, int(round(fny2 * fh)) + pad_y)
                                            if (cx2 - cx1) >= 240 and (cy2 - cy1) >= 180:
                                                save_img = frame_copy[cy1:cy2, cx1:cx2]
                                    ok_cap, cap_buf = reader._cv2.imencode(
                                        ".jpg",
                                        save_img,
                                        [int(reader._cv2.IMWRITE_JPEG_QUALITY), 88],
                                    )
                                    if ok_cap:
                                        stamp = datetime.now(timezone.utc).strftime("%Y%m%d_%H%M%S")
                                        out_name = f"autocap_{stamp}_{uuid.uuid4().hex[:6]}.jpg"
                                        atomic_write_bytes(
                                            capture_dir / out_name,
                                            cap_buf.tobytes(),
                                            mode=0o644,
                                        )
                                        last_auto_capture_mono = now_m
                                        last_captured_thumb = curr_thumb
                                        with shared_lock:
                                            field_state["auto_captured_ts"] = now_m
                                        print(
                                            f"Auto-captured rice field photo for 1st API analysis: "
                                            f"{out_name} (field_confidence={field_conf}%)",
                                            flush=True,
                                        )
                                _publish_fused_detections()
                    except Exception:
                        pass
                stop_event.wait(0.4)

        eagle_thread = threading.Thread(
            target=_eagle_eye_worker,
            name="scarecrow-eagle-eye",
            daemon=True,
        )
        eagle_thread.start()

    actual_res_label = f"{args.width}x{args.height}"
    try:
        while True:
            now_mono = time.monotonic()
            if reader._cv2 is not None:
                bgr = reader.read_bgr()
                online = bgr is not None
                if online and bgr is not None:
                    bh, bw = bgr.shape[:2]
                    actual_res_label = f"{bw}x{bh}"
                    with shared_lock:
                        latest_bgr["frame"] = bgr
                    if (now_mono - last_write) >= min_write_period:
                        if (now_mono - last_raw_write) >= 0.5 or args.once:
                            raw_bytes = reader.encode_bgr(bgr)
                            if raw_bytes is not None:
                                atomic_write_bytes(raw_frame_path, raw_bytes, mode=0o644)
                                last_raw_write = now_mono
                        preview_bgr = reader.resize_for_preview(
                            bgr, args.preview_width, args.preview_height
                        )
                        if detector is not None and detector.ready:
                            f_det: bool | None = None
                            f_conf = 0
                            f_box = None
                            if args.once:
                                boxes_snapshot, summary = detector.detect_frame(bgr)
                                motion_snapshot = list(detector.last_motion_regions)
                                atomic_write_json(detections_path, summary, mode=0o644)
                            else:
                                with shared_lock:
                                    boxes_snapshot = list(cached_boxes)
                                    motion_snapshot = list(cached_motion)
                                    f_det = field_state["detected"]
                                    f_conf = int(field_state["confidence"])
                                    f_box = field_state["box_norm"]
                            annotated = detector.annotate_frame(
                                preview_bgr,
                                boxes_snapshot,
                                motion_regions=motion_snapshot,
                                field_detected=f_det,
                                field_confidence=f_conf,
                                field_box_norm=f_box,
                            )
                            output_frame = reader.encode_bgr(annotated)
                        else:
                            output_frame = reader.encode_bgr(preview_bgr)
                        if output_frame is not None:
                            atomic_write_bytes(frame_path, output_frame, mode=0o644)
                            last_write = now_mono
            else:
                frame = reader.read_jpeg()
                online = frame is not None
                if online and frame is not None and (now_mono - last_write) >= min_write_period:
                    if (now_mono - last_raw_write) >= 0.5 or args.once:
                        atomic_write_bytes(raw_frame_path, frame, mode=0o644)
                        last_raw_write = now_mono
                    output_frame = frame
                    if detector is not None:
                        output_frame, summary = detector.process_jpeg(
                            frame,
                            quality=args.quality,
                        )
                        if (now_mono - last_detection_write) >= 0.5 or args.once:
                            atomic_write_json(detections_path, summary, mode=0o644)
                            last_detection_write = now_mono
                    atomic_write_bytes(frame_path, output_frame, mode=0o644)
                    last_write = now_mono

            if online != last_online or (now_mono - last_heartbeat) >= args.heartbeat_seconds:
                update_camera_telemetry(
                    telemetry_path,
                    camera_online=online,
                    device=args.device,
                )
                if online != last_online:
                    state = "ONLINE" if online else "OFFLINE"
                    detail = (
                        f"{args.device}, {actual_res_label} -> preview {args.preview_width}x{args.preview_height}"
                        if online
                        else args.device
                    )
                    print(f"USB camera status: {state} ({detail})", flush=True)
                last_online = online
                last_heartbeat = now_mono

            if args.once:
                return 0 if online else 2

            if not online:
                time.sleep(2.0)
    except KeyboardInterrupt:
        return 0
    finally:
        stop_event.set()
        if worker_thread is not None:
            worker_thread.join(timeout=2.0)
        if eagle_thread is not None:
            eagle_thread.join(timeout=2.0)
        reader.close()


if __name__ == "__main__":
    raise SystemExit(main())
