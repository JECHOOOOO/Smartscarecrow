"""Locked, atomic read-modify-write helper for live/telemetry.json."""

from __future__ import annotations

from collections.abc import Iterable
from contextlib import contextmanager
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import threading
from typing import Any, Iterator

try:
    import fcntl  # type: ignore[import-not-found]
except ImportError:  # Windows fallback (no advisory flock)
    fcntl = None  # type: ignore[assignment]


@contextmanager
def _telemetry_lock(lock_path: Path) -> Iterator[None]:
    """Acquire an advisory exclusive lock on Linux/Pi; no-op on Windows."""
    if fcntl is None:
        yield
        return
    lock_path.parent.mkdir(parents=True, exist_ok=True)
    with lock_path.open("a+", encoding="utf-8") as handle:
        fcntl.flock(handle.fileno(), fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(handle.fileno(), fcntl.LOCK_UN)


def telemetry_change_significant(prev: dict[str, Any] | None, curr: dict[str, Any]) -> bool:
    """Return True when DHT11 readings or online state changed enough to push promptly."""
    if not isinstance(curr, dict):
        return False
    if prev is None:
        return (
            curr.get("temperature") is not None
            or curr.get("humidity") is not None
            or "dht11_online" in curr
        )
    if prev.get("dht11_online") != curr.get("dht11_online"):
        return True
    for key, threshold in (("temperature", 0.5), ("humidity", 2.0)):
        old_val = prev.get(key)
        new_val = curr.get(key)
        old_num = isinstance(old_val, (int, float)) and not isinstance(old_val, bool)
        new_num = isinstance(new_val, (int, float)) and not isinstance(new_val, bool)
        if old_num != new_num:
            return True
        if old_num and new_num and abs(float(new_val) - float(old_val)) >= threshold:
            return True
    return False


def read_telemetry_dict(telemetry_path: Path) -> dict[str, Any]:
    """Read telemetry JSON safely, returning an empty dict if missing or invalid."""
    if not telemetry_path.exists():
        return {}
    try:
        loaded = json.loads(telemetry_path.read_text(encoding="utf-8"))
        return loaded if isinstance(loaded, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def merge_telemetry(
    telemetry_path: Path,
    updates: dict[str, Any],
    *,
    add_components: Iterable[str] = (),
    remove_keys: Iterable[str] = (),
    now: datetime | None = None,
    update_readings_at: bool = True,
    mode: int = 0o644,
) -> dict[str, Any]:
    """Safely merge sensor fields into live/telemetry.json without losing concurrent updates."""
    telemetry_path.parent.mkdir(parents=True, exist_ok=True)
    lock_path = telemetry_path.with_name(telemetry_path.name + ".lock")
    with _telemetry_lock(lock_path):
        existing = read_telemetry_dict(telemetry_path)

        configured = existing.get("configured_components")
        if isinstance(configured, list):
            components = [str(item) for item in configured]
        else:
            components = []
        for component in add_components:
            name = str(component).strip()
            if name and name not in components:
                components.append(name)
        if components or "configured_components" in existing or add_components:
            existing["configured_components"] = components

        for key in remove_keys:
            existing.pop(key, None)

        existing.update(updates)

        if update_readings_at:
            existing["readings_at"] = (now or datetime.now(timezone.utc)).isoformat()

        encoded = json.dumps(existing, indent=2, ensure_ascii=False).encode("utf-8")
        temporary = telemetry_path.with_name(
            f"{telemetry_path.name}.{os.getpid()}.{threading.get_ident()}.tmp"
        )
        try:
            temporary.write_bytes(encoded)
            try:
                os.chmod(temporary, mode)
            except OSError:
                pass
            temporary.replace(telemetry_path)
        finally:
            if temporary.exists():
                try:
                    temporary.unlink()
                except OSError:
                    pass
        return existing
