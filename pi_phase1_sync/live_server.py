"""HTTP server for Smart Scarecrow live feed, MJPEG camera stream, and capture trigger."""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import time
import uuid

try:
    from services.eagle_eye import touch_viewer_active
except Exception:
    def touch_viewer_active(*_args, **_kwargs) -> None:
        return None

MAX_UPLOAD_BYTES = 10 * 1024 * 1024


def detect_image_extension(data: bytes) -> str | None:
    if data.startswith(b"\xff\xd8\xff"):
        return ".jpg"
    if data.startswith(b"\x89PNG\r\n\x1a\n"):
        return ".png"
    if len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return ".webp"
    return None


def save_uploaded_image(
    capture_directory: Path,
    data: bytes,
    *,
    max_bytes: int = MAX_UPLOAD_BYTES,
) -> tuple[bool, dict[str, object], int]:
    """Validate and atomically save an uploaded image into test_images/ for Gemini analysis."""
    if len(data) < 256:
        return False, {"ok": False, "error": "Uploaded image is empty or too small."}, 400
    if len(data) > max_bytes:
        return False, {"ok": False, "error": "Image exceeds the 10 MB limit."}, 413
    ext = detect_image_extension(data)
    if ext is None:
        return (
            False,
            {"ok": False, "error": "Unsupported image format. Use JPG, PNG, or WEBP."},
            400,
        )

    capture_directory.mkdir(parents=True, exist_ok=True)
    now = datetime.now(timezone.utc)
    filename = f"upload_{now.strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}{ext}"
    destination = capture_directory / filename
    temporary = destination.with_suffix(ext + ".tmp")
    temporary.write_bytes(data)
    os.chmod(temporary, 0o644)
    temporary.replace(destination)
    return (
        True,
        {
            "ok": True,
            "filename": filename,
            "uploaded_at": now.isoformat(),
            "message": "Image uploaded and queued for Gemini analysis.",
        },
        200,
    )


def resolve_live_frame_path(
    live_directory: Path,
    frame_path: Path | None = None,
) -> Path:
    if frame_path is not None and frame_path.is_file():
        return frame_path
    shm = Path("/dev/shm/scarecrow_live.jpg")
    if shm.is_file():
        return shm
    return live_directory / "camera" / "live.jpg"


def capture_latest_frame(
    live_directory: Path,
    capture_directory: Path,
    *,
    frame_path: Path | None = None,
    max_age_seconds: float = 10.0,
) -> tuple[bool, dict[str, object], int]:
    """Copy a fresh unannotated USB webcam frame into test_images/ for Gemini analysis."""
    raw_shm = Path("/dev/shm/scarecrow_raw.jpg")
    if frame_path is None and raw_shm.is_file():
        target_frame = raw_shm
    elif frame_path is not None and frame_path.with_name("scarecrow_raw.jpg").is_file():
        target_frame = frame_path.with_name("scarecrow_raw.jpg")
    else:
        target_frame = resolve_live_frame_path(live_directory, frame_path)
    if not target_frame.is_file():
        return False, {"ok": False, "error": "USB camera feed is not available."}, 503

    age = time.time() - target_frame.stat().st_mtime
    if age > max_age_seconds:
        return (
            False,
            {"ok": False, "error": "USB camera feed is stale or offline."},
            503,
        )

    data = target_frame.read_bytes()
    if len(data) < 256 or not data.startswith(b"\xff\xd8"):
        return False, {"ok": False, "error": "USB camera frame is invalid."}, 503

    capture_directory.mkdir(parents=True, exist_ok=True)
    now = datetime.now(timezone.utc)
    filename = f"capture_{now.strftime('%Y%m%d_%H%M%S')}_{uuid.uuid4().hex[:6]}.jpg"
    destination = capture_directory / filename
    temporary = destination.with_suffix(".jpg.tmp")
    temporary.write_bytes(data)
    os.chmod(temporary, 0o644)
    temporary.replace(destination)
    return (
        True,
        {
            "ok": True,
            "filename": filename,
            "captured_at": now.isoformat(),
            "message": "Captured frame queued for Gemini analysis.",
        },
        200,
    )


class LiveFeedHandler(SimpleHTTPRequestHandler):
    capture_directory: Path = Path("test_images")
    frame_path: Path | None = None

    def end_headers(self) -> None:
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.send_header("Access-Control-Allow-Private-Network", "true")
        self.send_header("X-Content-Type-Options", "nosniff")
        clean_path = self.path.split("?", 1)[0]
        if (
            clean_path == "/"
            or clean_path.endswith(".json")
            or clean_path.endswith("/index.html")
            or clean_path.endswith("/flutter_bootstrap.js")
            or clean_path in ("/camera/live.jpg", "/camera/stream")
        ):
            self.send_header("Cache-Control", "no-store, max-age=0")
        else:
            self.send_header("Cache-Control", "public, max-age=86400")
        super().end_headers()

    def do_OPTIONS(self) -> None:
        self.send_response(204)
        self.end_headers()

    def do_GET(self) -> None:
        clean_path = self.path.split("?", 1)[0]
        if clean_path == "/camera/live.jpg":
            touch_viewer_active()
            self._serve_live_snapshot()
            return
        if clean_path == "/camera/stream":
            touch_viewer_active()
            self._serve_mjpeg_stream()
            return
        if clean_path == "/camera/detections.json":
            touch_viewer_active()
        super().do_GET()

    def do_POST(self) -> None:
        clean_path = self.path.split("?", 1)[0]
        if clean_path == "/api/capture":
            live_directory = Path(self.directory).resolve()
            _, payload, status = capture_latest_frame(
                live_directory,
                self.capture_directory,
                frame_path=self.frame_path,
            )
            self._send_json(payload, status=status)
            return
        if clean_path == "/api/upload":
            raw_length = self.headers.get("Content-Length", "").strip()
            try:
                content_length = int(raw_length)
            except ValueError:
                self._send_json(
                    {"ok": False, "error": "Missing or invalid Content-Length."},
                    status=400,
                )
                return
            if content_length <= 0:
                self._send_json(
                    {"ok": False, "error": "Uploaded image is empty or too small."},
                    status=400,
                )
                return
            if content_length > MAX_UPLOAD_BYTES:
                self._send_json(
                    {"ok": False, "error": "Image exceeds the 10 MB limit."},
                    status=413,
                )
                return
            data = self.rfile.read(content_length)
            _, payload, status = save_uploaded_image(self.capture_directory, data)
            self._send_json(payload, status=status)
            return
        self._send_json({"ok": False, "error": "Not found."}, status=404)

    def _serve_live_snapshot(self) -> None:
        live_directory = Path(self.directory).resolve()
        target = resolve_live_frame_path(live_directory, self.frame_path)
        if not target.is_file():
            self.send_error(404, "Camera frame unavailable")
            return
        try:
            data = target.read_bytes()
        except OSError:
            self.send_error(503, "Camera frame temporarily unavailable")
            return
        self.send_response(200)
        self.send_header("Content-Type", "image/jpeg")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _serve_mjpeg_stream(self) -> None:
        live_directory = Path(self.directory).resolve()
        target = resolve_live_frame_path(live_directory, self.frame_path)
        if not target.is_file():
            self.send_error(503, "USB camera stream unavailable")
            return
        self.send_response(200)
        self.send_header(
            "Content-Type",
            "multipart/x-mixed-replace; boundary=frame",
        )
        self.end_headers()
        last_mtime_ns = -1
        last_touch = time.monotonic()
        try:
            while True:
                now_m = time.monotonic()
                if (now_m - last_touch) >= 2.0:
                    touch_viewer_active()
                    last_touch = now_m
                target = resolve_live_frame_path(live_directory, self.frame_path)
                try:
                    stat = target.stat()
                except OSError:
                    time.sleep(0.2)
                    continue
                if stat.st_mtime_ns != last_mtime_ns:
                    try:
                        data = target.read_bytes()
                    except OSError:
                        time.sleep(0.05)
                        continue
                    if data.startswith(b"\xff\xd8"):
                        last_mtime_ns = stat.st_mtime_ns
                        header = (
                            b"--frame\r\n"
                            b"Content-Type: image/jpeg\r\n"
                            b"Content-Length: "
                            + str(len(data)).encode("ascii")
                            + b"\r\n\r\n"
                        )
                        self.wfile.write(header)
                        self.wfile.write(data)
                        self.wfile.write(b"\r\n")
                        self.wfile.flush()
                time.sleep(0.03)
        except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError, OSError):
            return

    def _send_json(self, payload: dict[str, object], *, status: int = 200) -> None:
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main() -> None:
    parser = argparse.ArgumentParser(description="Serve the mobile live-result feed.")
    parser.add_argument("--host", default="0.0.0.0")
    parser.add_argument("--port", default=8080, type=int)
    parser.add_argument("--directory", default="live")
    parser.add_argument("--capture-dir", default="test_images")
    parser.add_argument("--frame-path", default="/dev/shm/scarecrow_live.jpg")
    args = parser.parse_args()

    directory = Path(args.directory).expanduser().resolve()
    directory.mkdir(parents=True, exist_ok=True)
    capture_dir = Path(args.capture_dir).expanduser().resolve()
    configured_frame_path = Path(args.frame_path).expanduser()

    class ConfiguredHandler(LiveFeedHandler):
        capture_directory = capture_dir
        frame_path = configured_frame_path

    def handler(*handler_args, **handler_kwargs):
        return ConfiguredHandler(
            *handler_args,
            directory=str(directory),
            **handler_kwargs,
        )

    server = ThreadingHTTPServer((args.host, args.port), handler)
    print(f"Smart Scarecrow live feed: http://{args.host}:{args.port}", flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
