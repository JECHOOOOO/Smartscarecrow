"""Download open-source MobileNet-SSD weights for local Raspberry Pi detection."""

from __future__ import annotations

from pathlib import Path
import sys
import urllib.request


FILES = {
    "MobileNetSSD_deploy.prototxt": (
        "https://raw.githubusercontent.com/chuanqi305/MobileNet-SSD/master/deploy.prototxt",
        20_000,
    ),
    "MobileNetSSD_deploy.caffemodel": (
        "https://github.com/chuanqi305/MobileNet-SSD/raw/master/mobilenet_iter_73000.caffemodel",
        20_000_000,
    ),
}


def main() -> int:
    model_dir = Path(__file__).resolve().parent / "models"
    model_dir.mkdir(parents=True, exist_ok=True)
    for name, (url, min_bytes) in FILES.items():
        dest = model_dir / name
        if dest.is_file() and dest.stat().st_size >= min_bytes:
            print(f"Already present: {dest} ({dest.stat().st_size} bytes)")
            continue
        print(f"Downloading {name}...")
        tmp = dest.with_suffix(dest.suffix + ".tmp")
        try:
            urllib.request.urlretrieve(url, tmp)
        except Exception as exc:
            print(f"ERROR downloading {name}: {exc}", file=sys.stderr)
            tmp.unlink(missing_ok=True)
            return 2
        size = tmp.stat().st_size
        if size < min_bytes:
            print(
                f"ERROR: {name} is too small ({size} bytes < {min_bytes}).",
                file=sys.stderr,
            )
            tmp.unlink(missing_ok=True)
            return 2
        tmp.replace(dest)
        print(f"Saved: {dest} ({size} bytes)")
    print("MobileNet-SSD model ready!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
