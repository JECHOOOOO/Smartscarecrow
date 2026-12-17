"""Download open-source YOLOv8n ONNX (and optional legacy MobileNet-SSD) weights for Raspberry Pi."""

from __future__ import annotations

import argparse
from pathlib import Path
import sys
import urllib.request


YOLO_FILES: dict[str, tuple[list[str], int]] = {
    "yolov8n.onnx": (
        [
            "https://huggingface.co/Kalray/yolov8/resolve/main/yolov8n.onnx",
            "https://huggingface.co/SpotLab/YOLOv8Detection/resolve/3005c6751fb19cdeb6b10c066185908faf66a097/yolov8n.onnx",
        ],
        10_000_000,
    ),
}

MOBILENET_FILES: dict[str, tuple[list[str], int]] = {
    "MobileNetSSD_deploy.prototxt": (
        [
            "https://raw.githubusercontent.com/chuanqi305/MobileNet-SSD/master/deploy.prototxt",
        ],
        20_000,
    ),
    "MobileNetSSD_deploy.caffemodel": (
        [
            "https://github.com/chuanqi305/MobileNet-SSD/raw/master/mobilenet_iter_73000.caffemodel",
        ],
        20_000_000,
    ),
}


def _download_with_mirrors(dest: Path, urls: list[str], min_bytes: int) -> bool:
    if dest.is_file() and dest.stat().st_size >= min_bytes:
        print(f"Already present: {dest} ({dest.stat().st_size} bytes)")
        return True

    tmp = dest.with_suffix(dest.suffix + ".tmp")
    for url in urls:
        print(f"Downloading {dest.name} from {url} ...")
        try:
            urllib.request.urlretrieve(url, tmp)
        except Exception as exc:
            print(f"Mirror failed ({url}): {exc}", file=sys.stderr)
            tmp.unlink(missing_ok=True)
            continue
        size = tmp.stat().st_size
        if size < min_bytes:
            print(
                f"Downloaded file too small ({size} bytes < {min_bytes}), trying next mirror...",
                file=sys.stderr,
            )
            tmp.unlink(missing_ok=True)
            continue
        tmp.replace(dest)
        print(f"Saved: {dest} ({size} bytes)")
        return True

    return False


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Download local ONNX/SSD detector weights for Smart Scarecrow Pi."
    )
    parser.add_argument(
        "--with-mobilenet",
        action="store_true",
        help="Also download legacy MobileNet-SSD fallback weights.",
    )
    args = parser.parse_args(argv)

    model_dir = Path(__file__).resolve().parent / "models"
    model_dir.mkdir(parents=True, exist_ok=True)

    targets = dict(YOLO_FILES)
    if args.with_mobilenet:
        targets.update(MOBILENET_FILES)

    for name, (urls, min_bytes) in targets.items():
        if not _download_with_mirrors(model_dir / name, urls, min_bytes):
            print(f"ERROR: Failed to download {name} from all mirrors.", file=sys.stderr)
            return 2

    print("Detector model(s) ready!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
