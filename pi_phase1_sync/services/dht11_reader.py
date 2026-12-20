"""DHT11 temperature & humidity reader and resilient telemetry updater (BCM GPIO 17)."""

from __future__ import annotations

from collections.abc import Callable
from datetime import datetime, timezone
import math
from pathlib import Path
import time
from typing import Any

from services.telemetry_store import merge_telemetry

DEFAULT_DHT11_GPIO = 17
MIN_TEMP_C = 0.0
MAX_TEMP_C = 60.0
MIN_HUMIDITY_PCT = 5.0
MAX_HUMIDITY_PCT = 100.0


def validate_dht11_reading(temperature: Any, humidity: Any) -> tuple[float, float] | None:
    """Validate and round a DHT11 reading to (temp_c, humidity_pct), or return None."""
    if temperature is None or humidity is None:
        return None
    if isinstance(temperature, bool) or isinstance(humidity, bool):
        return None
    try:
        temp_c = float(temperature)
        hum_pct = float(humidity)
    except (TypeError, ValueError):
        return None
    if not (math.isfinite(temp_c) and math.isfinite(hum_pct)):
        return None
    if not (MIN_TEMP_C <= temp_c <= MAX_TEMP_C):
        return None
    if not (MIN_HUMIDITY_PCT <= hum_pct <= MAX_HUMIDITY_PCT):
        return None
    return (round(temp_c, 1), round(hum_pct, 1))


def find_iio_dht11_device(sysfs_root: Path = Path("/sys/bus/iio/devices")) -> Path | None:
    """Locate a kernel dht11 IIO sysfs device if the dtoverlay is active."""
    if not sysfs_root.is_dir():
        return None
    for candidate in sorted(sysfs_root.glob("iio:device*")):
        temp_file = candidate / "in_temp_input"
        hum_file = candidate / "in_humidityrelative_input"
        if temp_file.is_file() and hum_file.is_file():
            return candidate
    return None


def read_iio_dht11(sysfs_root: Path = Path("/sys/bus/iio/devices")) -> tuple[float, float] | None:
    """Read DHT11 temperature (°C) and humidity (%) from Linux IIO sysfs if present."""
    device = find_iio_dht11_device(sysfs_root)
    if device is None:
        return None
    try:
        raw_temp = (device / "in_temp_input").read_text(encoding="utf-8").strip()
        raw_hum = (device / "in_humidityrelative_input").read_text(encoding="utf-8").strip()
        temp_c = float(int(raw_temp)) / 1000.0
        hum_pct = float(int(raw_hum)) / 1000.0
    except (OSError, ValueError):
        return None
    return validate_dht11_reading(temp_c, hum_pct)


class Dht11HardwareReader:
    """Reads a 3-pin DHT11 sensor via IIO sysfs (preferred if enabled) or adafruit-circuitpython-dht."""

    def __init__(
        self,
        gpio_pin: int = DEFAULT_DHT11_GPIO,
        *,
        sysfs_root: Path = Path("/sys/bus/iio/devices"),
        backend: str = "auto",
    ) -> None:
        self.gpio_pin = int(gpio_pin)
        self.sysfs_root = sysfs_root
        self.backend_name = "unavailable"
        self.init_error: str | None = None
        self._sensor: Any = None
        self._iio_device: Path | None = None

        normalized = (backend or "auto").strip().lower()
        if normalized in ("auto", "iio"):
            found = find_iio_dht11_device(sysfs_root)
            if found is not None:
                self._iio_device = found
                self.backend_name = "iio_sysfs"
                return
            if normalized == "iio":
                self.init_error = "No IIO DHT11 device found under /sys/bus/iio/devices"
                return

        self._init_adafruit()

    def _init_adafruit(self) -> None:
        try:
            import adafruit_dht  # type: ignore[import-not-found]
            import board  # type: ignore[import-not-found]
        except Exception as exc:
            self.backend_name = "adafruit_dht"
            self.init_error = f"adafruit-circuitpython-dht / libgpiod2 not installed ({type(exc).__name__})"
            return

        pin_attr = f"D{self.gpio_pin}"
        board_pin = getattr(board, pin_attr, None)
        if board_pin is None:
            self.backend_name = "adafruit_dht"
            self.init_error = f"Unsupported BCM GPIO pin: {pin_attr}"
            return

        try:
            self._sensor = adafruit_dht.DHT11(board_pin, use_pulseio=False)
            self.backend_name = "adafruit_dht"
            self.init_error = None
        except Exception as exc:
            self._sensor = None
            self.backend_name = "adafruit_dht"
            self.init_error = f"DHT11 init failed on GPIO{self.gpio_pin}: {type(exc).__name__}"

    def read_once(self) -> tuple[float, float]:
        """Perform a single DHT11 read; raises RuntimeError on transient failure or missing backend."""
        if self.init_error is not None:
            raise RuntimeError(self.init_error)

        if self._iio_device is not None:
            reading = read_iio_dht11(self.sysfs_root)
            if reading is None:
                raise RuntimeError("IIO DHT11 read returned invalid or unavailable data")
            return reading

        if self._sensor is None:
            raise RuntimeError("DHT11 reader is not initialized")

        try:
            raw_temp = self._sensor.temperature
            raw_hum = self._sensor.humidity
        except RuntimeError as exc:
            # Expected occasional checksum/timing glitch from single-wire DHT11 protocol.
            raise RuntimeError(str(exc)[:140] or "DHT11 checksum/timing read error") from exc
        except Exception as exc:
            raise RuntimeError(f"DHT11 read error: {type(exc).__name__}") from exc

        validated = validate_dht11_reading(raw_temp, raw_hum)
        if validated is None:
            raise RuntimeError(
                f"DHT11 returned out-of-range reading (t={raw_temp!r}, h={raw_hum!r})"
            )
        return validated

    def read_with_retries(
        self,
        *,
        attempts: int = 5,
        retry_delay: float = 2.2,
        sleep_fn: Callable[[float], None] = time.sleep,
    ) -> tuple[tuple[float, float] | None, str | None]:
        """Retry transient DHT11 reads; return ((temp_c, hum_pct), None) or (None, last_error)."""
        total = max(1, int(attempts))
        last_error = "No read attempted"
        for idx in range(total):
            try:
                return self.read_once(), None
            except RuntimeError as exc:
                last_error = str(exc)
                if self.init_error is not None:
                    break
                if idx < total - 1:
                    sleep_fn(max(0.1, float(retry_delay)))
        return None, last_error

    def close(self) -> None:
        sensor = self._sensor
        self._sensor = None
        if sensor is not None:
            try:
                sensor.exit()
            except Exception:
                pass


class Dht11TelemetryUpdater:
    """Writes DHT11 state into telemetry.json with transient-glitch tolerance."""

    def __init__(
        self,
        telemetry_path: Path,
        *,
        gpio_pin: int = DEFAULT_DHT11_GPIO,
        max_failures: int = 5,
        backend_name: str = "adafruit_dht",
    ) -> None:
        self.telemetry_path = telemetry_path
        self.gpio_pin = int(gpio_pin)
        self.max_failures = max(1, int(max_failures))
        self.backend_name = backend_name
        self.consecutive_failures = 0
        self.has_ever_succeeded = False

    def record_success(
        self,
        temperature: float,
        humidity: float,
        *,
        now: datetime | None = None,
    ) -> dict[str, Any]:
        validated = validate_dht11_reading(temperature, humidity)
        if validated is None:
            raise ValueError(f"Invalid DHT11 reading: t={temperature!r}, h={humidity!r}")
        temp_c, hum_pct = validated
        self.consecutive_failures = 0
        self.has_ever_succeeded = True
        ts = now or datetime.now(timezone.utc)
        ts_iso = ts.isoformat()
        return merge_telemetry(
            self.telemetry_path,
            {
                "temperature": temp_c,
                "humidity": hum_pct,
                "dht11_online": True,
                "dht11_gpio": self.gpio_pin,
                "dht11_backend": self.backend_name,
                "dht11_readings_at": ts_iso,
                "dht11_error": None,
            },
            add_components=("dht11_online",),
            now=ts,
            update_readings_at=True,
        )

    def record_failure(
        self,
        error_message: str,
        *,
        now: datetime | None = None,
    ) -> dict[str, Any]:
        self.consecutive_failures += 1
        short_error = (error_message or "DHT11 read failed").strip()[:160]
        ts = now or datetime.now(timezone.utc)

        if self.has_ever_succeeded and self.consecutive_failures < self.max_failures:
            # Transient glitch tolerance: keep last valid temperature/humidity and dht11_readings_at.
            return merge_telemetry(
                self.telemetry_path,
                {
                    "dht11_error": short_error,
                },
                add_components=("dht11_online",),
                now=ts,
                update_readings_at=False,
            )

        return merge_telemetry(
            self.telemetry_path,
            {
                "dht11_online": False,
                "temperature": None,
                "humidity": None,
                "dht11_gpio": self.gpio_pin,
                "dht11_backend": self.backend_name,
                "dht11_error": short_error,
            },
            add_components=("dht11_online",),
            now=ts,
            update_readings_at=True,
        )
