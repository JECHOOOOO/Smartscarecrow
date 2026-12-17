"""Automatically analyze new images placed in the Phase 1 test-images folder."""

from __future__ import annotations

import argparse
import hashlib
import json
import logging
from logging.handlers import RotatingFileHandler
from pathlib import Path
import subprocess
import sys
import time
from typing import Callable
from zoneinfo import ZoneInfo
from datetime import datetime


PROJECT_ROOT = Path(__file__).resolve().parent
SUPPORTED_SUFFIXES = {".jpg", ".jpeg", ".png", ".webp"}
PACIFIC_TIME = ZoneInfo("America/Los_Angeles")
Runner = Callable[[Path], tuple[int, str]]


def pacific_quota_day() -> str:
    """Return the date used by Gemini's midnight-Pacific daily reset."""
    return datetime.now(PACIFIC_TIME).date().isoformat()


def file_signature(path: Path) -> str:
    stat = path.stat()
    return f"{stat.st_size}:{stat.st_mtime_ns}"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def discover_images(directory: Path) -> list[Path]:
    return sorted(
        (
            path
            for path in directory.iterdir()
            if path.is_file() and path.suffix.lower() in SUPPORTED_SUFFIXES
        ),
        key=lambda path: (path.stat().st_mtime_ns, path.name.lower()),
    )


def new_state() -> dict:
    return {
        "version": 1,
        "quota_day": pacific_quota_day(),
        "processed_today": 0,
        "files": {},
        "content_hashes": [],
    }


def load_state(path: Path) -> tuple[dict, bool]:
    if not path.exists():
        return new_state(), True
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Cannot read watcher state: {exc}") from exc
    if not isinstance(payload, dict) or payload.get("version") != 1:
        raise RuntimeError("Watcher state has an unsupported format.")
    payload.setdefault("files", {})
    payload.setdefault("content_hashes", [])
    payload.setdefault("processed_today", 0)
    payload.setdefault("quota_day", pacific_quota_day())
    return payload, False


def save_state(path: Path, state: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(
        json.dumps(state, indent=2, ensure_ascii=False),
        encoding="utf-8",
    )
    temporary.replace(path)


def run_analysis(image_path: Path) -> tuple[int, str]:
    command = [
        sys.executable,
        str(PROJECT_ROOT / "main.py"),
        "--image",
        str(image_path),
        "--no-firebase",
        "--publish-live",
    ]
    try:
        completed = subprocess.run(
            command,
            cwd=PROJECT_ROOT,
            capture_output=True,
            text=True,
            timeout=180,
            check=False,
        )
    except subprocess.TimeoutExpired:
        return 2, "Gemini analysis timed out after 180 seconds."
    output = "\n".join(
        part.strip() for part in (completed.stdout, completed.stderr) if part.strip()
    )
    return completed.returncode, output


def build_warm_runner(logger: logging.Logger) -> Runner:
    """Create a persistent in-process Gemini runner to avoid ~12s Pi cold-start subprocess overhead."""
    try:
        from config import Settings
        from services.gemini_service import GeminiError, GeminiService
        from services.image_service import ImageValidationError, validate_image
        from services.live_publisher import LivePublishError, publish_live_result

        settings = Settings.from_env(require_gemini=True, require_firebase=False)
        gemini = GeminiService(
            settings.gemini_api_key,
            settings.gemini_model,
            timeout_seconds=settings.gemini_timeout_seconds,
        )
        logger.info("Warm in-process Gemini runner ready (model=%s).", settings.gemini_model)

        def _warm_run(image_path: Path) -> tuple[int, str]:
            try:
                image = validate_image(
                    image_path,
                    max_bytes=settings.max_image_bytes,
                    max_dimension=settings.max_image_dimension,
                    max_pixels=settings.max_image_pixels,
                )
                analysis = gemini.analyze(image)
                live_payload = publish_live_result(
                    PROJECT_ROOT / "live",
                    image=image,
                    analysis=analysis,
                    zone="UNASSIGNED",
                    camera_angle=-1,
                    device_id=settings.device_id,
                )
                lines = [
                    f"Classification: {analysis['classification']} ({analysis['confidence']}%)",
                    f"Live mobile result: {live_payload['analysis_id']}",
                ]
                return 0, "\n".join(lines)
            except (ImageValidationError, GeminiError, LivePublishError) as exc:
                return 2, f"ERROR: {exc}"
            except Exception as exc:
                return 2, f"ERROR: {type(exc).__name__}: {exc}"

        return _warm_run
    except Exception as exc:
        logger.warning(
            "Falling back to subprocess runner (warm init skipped: %s).",
            type(exc).__name__,
        )
        return run_analysis


def initialize_existing(directory: Path, state: dict) -> None:
    for image in discover_images(directory):
        state["files"][image.name] = {
            "signature": file_signature(image),
            "status": "existing_at_watcher_install",
        }


def process_once(
    directory: Path,
    state_path: Path,
    *,
    daily_limit: int,
    minimum_age_seconds: float = 0.4,
    runner: Runner = run_analysis,
    logger: logging.Logger | None = None,
) -> list[tuple[str, str]]:
    log = logger or logging.getLogger("image_watcher")
    state, first_start = load_state(state_path)
    if first_start:
        initialize_existing(directory, state)
        save_state(state_path, state)
        log.info("Watcher initialized with %d existing images.", len(state["files"]))
        return []

    current_day = pacific_quota_day()
    if state["quota_day"] != current_day:
        state["quota_day"] = current_day
        state["processed_today"] = 0
        save_state(state_path, state)
        log.info("Daily safety counter reset for Pacific quota day %s.", current_day)

    results: list[tuple[str, str]] = []
    now = time.time()
    known_hashes = set(state["content_hashes"])
    for image in discover_images(directory):
        signature = file_signature(image)
        previous = state["files"].get(image.name)
        if previous and previous.get("signature") == signature:
            continue
        if now - image.stat().st_mtime < minimum_age_seconds:
            continue
        if state["processed_today"] >= daily_limit:
            results.append((image.name, "daily_limit_reached"))
            log.warning(
                "Daily safety limit (%d images) reached; waiting for Pacific reset.",
                daily_limit,
            )
            break

        content_hash = sha256_file(image)
        if content_hash in known_hashes:
            state["files"][image.name] = {
                "signature": signature,
                "sha256": content_hash,
                "status": "duplicate_skipped",
                "recorded_at": datetime.now().astimezone().isoformat(),
            }
            save_state(state_path, state)
            results.append((image.name, "duplicate_skipped"))
            log.info("Skipped duplicate image: %s", image.name)
            continue

        # Reserve one image slot before the external request. main.py may use one
        # additional request only when Gemini returns malformed JSON, so 200 image
        # slots stay below the 500-RPD project limit even in the worst case.
        state["processed_today"] += 1
        state["files"][image.name] = {
            "signature": signature,
            "sha256": content_hash,
            "status": "processing",
            "recorded_at": datetime.now().astimezone().isoformat(),
        }
        state["content_hashes"] = (state["content_hashes"] + [content_hash])[-1000:]
        known_hashes.add(content_hash)
        save_state(state_path, state)

        log.info(
            "Processing %s (%d/%d for Pacific quota day %s).",
            image.name,
            state["processed_today"],
            daily_limit,
            state["quota_day"],
        )
        return_code, output = runner(image)
        status = "completed" if return_code == 0 else "failed"
        state["files"][image.name].update(
            {
                "status": status,
                "return_code": return_code,
                "finished_at": datetime.now().astimezone().isoformat(),
            }
        )
        save_state(state_path, state)
        results.append((image.name, status))
        if return_code == 0:
            log.info("Completed and published: %s\n%s", image.name, output)
        else:
            log.error("Analysis failed for %s\n%s", image.name, output)

    return results


def configure_logging(log_path: Path) -> logging.Logger:
    log_path.parent.mkdir(parents=True, exist_ok=True)
    logger = logging.getLogger("image_watcher")
    logger.setLevel(logging.INFO)
    if not logger.handlers:
        formatter = logging.Formatter("%(asctime)s %(levelname)s %(message)s")
        file_handler = RotatingFileHandler(
            log_path,
            maxBytes=2 * 1024 * 1024,
            backupCount=3,
            encoding="utf-8",
        )
        file_handler.setFormatter(formatter)
        logger.addHandler(file_handler)
        stream_handler = logging.StreamHandler()
        stream_handler.setFormatter(formatter)
        logger.addHandler(stream_handler)
    return logger


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Watch a folder for new field images.")
    parser.add_argument("--directory", type=Path, default=PROJECT_ROOT / "test_images")
    parser.add_argument("--state", type=Path, default=PROJECT_ROOT / "logs/image_watcher_state.json")
    parser.add_argument("--log", type=Path, default=PROJECT_ROOT / "logs/image_watcher.log")
    parser.add_argument("--interval", type=float, default=0.8)
    parser.add_argument("--daily-limit", type=int, default=200)
    parser.add_argument("--once", action="store_true")
    return parser


def main() -> int:
    args = build_parser().parse_args()
    if args.interval <= 0 or args.daily_limit <= 0:
        print("ERROR: interval and daily limit must be greater than zero.", file=sys.stderr)
        return 2
    directory = args.directory.expanduser().resolve()
    if not directory.is_dir():
        print(f"ERROR: watch directory does not exist: {directory}", file=sys.stderr)
        return 2
    state_path = args.state.expanduser().resolve()
    logger = configure_logging(args.log.expanduser().resolve())
    active_runner = build_warm_runner(logger)
    logger.info(
        "Image watcher started: folder=%s interval=%.1fs daily_limit=%d",
        directory,
        args.interval,
        args.daily_limit,
    )
    while True:
        try:
            process_once(
                directory,
                state_path,
                daily_limit=args.daily_limit,
                runner=active_runner,
                logger=logger,
            )
        except Exception:
            logger.exception("Unexpected watcher error; monitoring will continue.")
        if args.once:
            return 0
        time.sleep(args.interval)


if __name__ == "__main__":
    raise SystemExit(main())
