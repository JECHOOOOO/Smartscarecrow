"""Daemon CLI for reading a 3-pin DHT11 sensor on Raspberry Pi GPIO 17 into live/telemetry.json."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import signal
import threading
import time

from services.dht11_reader import (
    DEFAULT_DHT11_GPIO,
    Dht11HardwareReader,
    Dht11TelemetryUpdater,
)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Read DHT11 temperature & humidity into live/telemetry.json."
    )
    parser.add_argument("--gpio", type=int, default=DEFAULT_DHT11_GPIO)
    parser.add_argument("--live-dir", type=Path, default=Path("live"))
    parser.add_argument("--interval", type=float, default=10.0)
    parser.add_argument("--retries", type=int, default=5)
    parser.add_argument("--retry-delay", type=float, default=2.2)
    parser.add_argument("--max-failures", type=int, default=5)
    parser.add_argument("--once", action="store_true")
    return parser


def _should_log_reading(
    last_online: bool | None,
    last_temp: float | None,
    last_hum: float | None,
    curr_temp: float,
    curr_hum: float,
) -> bool:
    if last_online is not True or last_temp is None or last_hum is None:
        return True
    return abs(curr_temp - last_temp) >= 0.5 or abs(curr_hum - last_hum) >= 1.0


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    live_dir = args.live_dir.expanduser().resolve()
    telemetry_path = live_dir / "telemetry.json"
    interval = max(2.5, float(args.interval))

    stop_event = threading.Event()

    def _handle_stop(_signum, _frame) -> None:
        stop_event.set()

    signal.signal(signal.SIGTERM, _handle_stop)
    signal.signal(signal.SIGINT, _handle_stop)

    reader = Dht11HardwareReader(gpio_pin=args.gpio)
    updater = Dht11TelemetryUpdater(
        telemetry_path,
        gpio_pin=args.gpio,
        max_failures=args.max_failures,
        backend_name=reader.backend_name,
    )

    if args.once:
        try:
            reading, err = reader.read_with_retries(
                attempts=args.retries,
                retry_delay=args.retry_delay,
            )
            if reading is not None:
                temp_c, hum_pct = reading
                payload = updater.record_success(temp_c, hum_pct)
                print(json.dumps(payload, indent=2, ensure_ascii=False), flush=True)
                return 0
            payload = updater.record_failure(err or "DHT11 read failed")
            print(json.dumps(payload, indent=2, ensure_ascii=False), flush=True)
            return 1
        finally:
            reader.close()

    print(
        f"Smart Scarecrow DHT11 daemon started: gpio=GPIO{args.gpio} "
        f"backend={reader.backend_name} interval={interval:.1f}s -> {telemetry_path}",
        flush=True,
    )
    if reader.init_error:
        print(f"DHT11 initialization warning: {reader.init_error}", flush=True)

    last_online: bool | None = None
    last_temp: float | None = None
    last_hum: float | None = None

    try:
        while not stop_event.is_set():
            cycle_start = time.monotonic()
            reading, err = reader.read_with_retries(
                attempts=args.retries,
                retry_delay=args.retry_delay,
                sleep_fn=lambda delay: stop_event.wait(delay),
            )
            if stop_event.is_set():
                break

            if reading is not None:
                temp_c, hum_pct = reading
                updater.record_success(temp_c, hum_pct)
                if _should_log_reading(last_online, last_temp, last_hum, temp_c, hum_pct):
                    print(
                        f"DHT11 status: ONLINE (GPIO{args.gpio}, {temp_c:.1f} C, {hum_pct:.1f}% RH)",
                        flush=True,
                    )
                last_online = True
                last_temp = temp_c
                last_hum = hum_pct
            else:
                reason = err or "DHT11 read failed"
                updated = updater.record_failure(reason)
                now_online = bool(updated.get("dht11_online", False))
                if last_online is not False or not now_online:
                    if now_online:
                        print(
                            f"DHT11 transient read error ({updater.consecutive_failures}/{updater.max_failures}): {reason}",
                            flush=True,
                        )
                    elif last_online is not False:
                        print(
                            f"DHT11 status: OFFLINE (GPIO{args.gpio}): {reason}",
                            flush=True,
                        )
                last_online = now_online
                if not now_online:
                    last_temp = None
                    last_hum = None

            elapsed = time.monotonic() - cycle_start
            remaining = max(0.5, interval - elapsed)
            stop_event.wait(remaining)
    finally:
        reader.close()

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
