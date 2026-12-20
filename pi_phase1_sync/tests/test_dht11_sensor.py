"""Unit tests for shared telemetry locking, DHT11 parsing/updater, and sync change detection."""

from __future__ import annotations

from datetime import datetime, timezone
import json
from pathlib import Path

from services.dht11_reader import (
    Dht11TelemetryUpdater,
    read_iio_dht11,
    validate_dht11_reading,
)
from services.telemetry_store import merge_telemetry, telemetry_change_significant


def test_merge_telemetry_preserves_camera_and_dht11_fields(tmp_path: Path) -> None:
    telemetry_path = tmp_path / "telemetry.json"
    t1 = datetime(2026, 12, 20, 8, 0, tzinfo=timezone.utc)
    t2 = datetime(2026, 12, 20, 8, 1, tzinfo=timezone.utc)

    merge_telemetry(
        telemetry_path,
        {"camera_online": True, "camera_device": "/dev/video0"},
        add_components=("camera_online",),
        now=t1,
    )
    updated = merge_telemetry(
        telemetry_path,
        {
            "temperature": 29.5,
            "humidity": 68.0,
            "dht11_online": True,
            "dht11_gpio": 17,
            "dht11_readings_at": t2.isoformat(),
        },
        add_components=("dht11_online", "camera_online"),
        now=t2,
    )

    persisted = json.loads(telemetry_path.read_text(encoding="utf-8"))
    assert updated == persisted
    assert persisted["camera_online"] is True
    assert persisted["camera_device"] == "/dev/video0"
    assert persisted["temperature"] == 29.5
    assert persisted["humidity"] == 68.0
    assert persisted["dht11_online"] is True
    assert persisted["configured_components"] == ["camera_online", "dht11_online"]
    assert persisted["readings_at"] == t2.isoformat()


def test_validate_dht11_reading_bounds_and_invalid_values() -> None:
    assert validate_dht11_reading(29.46, 68) == (29.5, 68.0)
    assert validate_dht11_reading(0, 5) == (0.0, 5.0)
    assert validate_dht11_reading(60, 100) == (60.0, 100.0)

    assert validate_dht11_reading(None, 60) is None
    assert validate_dht11_reading(28, None) is None
    assert validate_dht11_reading(True, 60) is None
    assert validate_dht11_reading(-5, 60) is None
    assert validate_dht11_reading(65, 60) is None
    assert validate_dht11_reading(28, 2) is None
    assert validate_dht11_reading(28, 105) is None
    assert validate_dht11_reading(float("nan"), 60) is None
    assert validate_dht11_reading("bad", 60) is None


def test_dht11_updater_success_transient_glitch_and_disconnect(tmp_path: Path) -> None:
    telemetry_path = tmp_path / "telemetry.json"
    t1 = datetime(2026, 12, 20, 8, 10, tzinfo=timezone.utc)
    t2 = datetime(2026, 12, 20, 8, 11, tzinfo=timezone.utc)
    t3 = datetime(2026, 12, 20, 8, 12, tzinfo=timezone.utc)
    updater = Dht11TelemetryUpdater(telemetry_path, gpio_pin=17, max_failures=3)

    ok = updater.record_success(30.0, 71.0, now=t1)
    assert ok["dht11_online"] is True
    assert ok["temperature"] == 30.0
    assert ok["humidity"] == 71.0
    assert ok["dht11_gpio"] == 17
    assert ok["dht11_readings_at"] == t1.isoformat()
    assert ok["dht11_error"] is None

    # 1st and 2nd transient failures preserve last valid values and timestamp
    glitch1 = updater.record_failure("Checksum did not validate", now=t2)
    assert glitch1["dht11_online"] is True
    assert glitch1["temperature"] == 30.0
    assert glitch1["humidity"] == 71.0
    assert glitch1["dht11_readings_at"] == t1.isoformat()
    assert glitch1["readings_at"] == t1.isoformat()
    assert "Checksum" in glitch1["dht11_error"]

    glitch2 = updater.record_failure("Timeout", now=t2)
    assert glitch2["dht11_online"] is True
    assert glitch2["temperature"] == 30.0

    # 3rd consecutive failure transitions offline and clears numeric readings
    offline = updater.record_failure("No response on GPIO17", now=t3)
    assert offline["dht11_online"] is False
    assert offline["temperature"] is None
    assert offline["humidity"] is None
    assert offline["dht11_readings_at"] == t1.isoformat()
    assert offline["readings_at"] == t3.isoformat()


def test_read_iio_dht11_parses_millidegrees_and_millipercent(tmp_path: Path) -> None:
    # Avoid ':' in folder names on Windows while still exercising real file reads.
    dev = tmp_path / "iio_device0"
    dev.mkdir(parents=True)
    (dev / "in_temp_input").write_text("28500\n", encoding="utf-8")
    (dev / "in_humidityrelative_input").write_text("67000\n", encoding="utf-8")

    class _FakeSysfsRoot:
        def is_dir(self) -> bool:
            return True

        def glob(self, pattern: str):
            assert pattern == "iio:device*"
            return [dev]

    assert read_iio_dht11(_FakeSysfsRoot()) == (28.5, 67.0)  # type: ignore[arg-type]

    (dev / "in_temp_input").write_text("99000\n", encoding="utf-8")
    assert read_iio_dht11(_FakeSysfsRoot()) is None  # type: ignore[arg-type]


def test_telemetry_change_significant_in_sync_firebase() -> None:
    assert telemetry_change_significant(None, {"camera_online": True}) is False
    assert telemetry_change_significant(None, {"temperature": 29.0, "humidity": 65.0}) is True
    assert telemetry_change_significant(None, {"dht11_online": False}) is True

    base = {"dht11_online": True, "temperature": 29.0, "humidity": 65.0}
    assert telemetry_change_significant(base, dict(base)) is False
    assert telemetry_change_significant(base, {**base, "temperature": 29.3, "humidity": 66.0}) is False
    assert telemetry_change_significant(base, {**base, "temperature": 29.5}) is True
    assert telemetry_change_significant(base, {**base, "humidity": 67.0}) is True
    assert telemetry_change_significant(base, {**base, "dht11_online": False}) is True
    assert telemetry_change_significant(base, {**base, "temperature": None}) is True
