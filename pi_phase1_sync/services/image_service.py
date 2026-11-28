"""Image and rice-field zone validation."""

from __future__ import annotations

import io
import warnings
from dataclasses import dataclass
from pathlib import Path

from PIL import Image, UnidentifiedImageError


SUPPORTED_FORMATS = {
    "JPEG": ("image/jpeg", ".jpg"),
    "PNG": ("image/png", ".png"),
    "WEBP": ("image/webp", ".webp"),
}
ZONE_RANGES = {
    "A": (0, 90),
    "B": (91, 180),
    "C": (181, 270),
    "D": (271, 359),
}


class ImageValidationError(ValueError):
    """Raised when an input is missing, unsafe, or not a supported image."""


@dataclass(frozen=True)
class ValidatedImage:
    source_path: Path
    data: bytes
    mime_type: str
    suffix: str
    width: int
    height: int
    was_resized: bool


def validate_zone_angle(zone: str, angle: int) -> tuple[str, int]:
    normalized_zone = zone.strip().upper()
    if normalized_zone not in ZONE_RANGES:
        raise ImageValidationError("Zone must be A, B, C, or D.")
    if isinstance(angle, bool) or not isinstance(angle, int) or not 0 <= angle <= 359:
        raise ImageValidationError("Camera angle must be an integer from 0 to 359.")
    minimum, maximum = ZONE_RANGES[normalized_zone]
    if not minimum <= angle <= maximum:
        raise ImageValidationError(
            f"Angle {angle} does not belong to Zone {normalized_zone} "
            f"({minimum}–{maximum} degrees)."
        )
    return normalized_zone, angle


def validate_image(
    image_path: str | Path,
    *,
    max_bytes: int = 10 * 1024 * 1024,
    max_dimension: int = 4096,
    max_pixels: int = 40_000_000,
) -> ValidatedImage:
    path = Path(image_path).expanduser().resolve()
    if not path.is_file():
        raise ImageValidationError(f"Image does not exist: {path}")
    if path.stat().st_size > max_bytes:
        raise ImageValidationError(
            f"Image exceeds the configured {max_bytes}-byte size limit."
        )

    try:
        raw = path.read_bytes()
        with warnings.catch_warnings():
            warnings.simplefilter("error", Image.DecompressionBombWarning)
            with Image.open(io.BytesIO(raw)) as probe:
                actual_format = (probe.format or "").upper()
                width, height = probe.size
                if actual_format not in SUPPORTED_FORMATS:
                    raise ImageValidationError(
                        "Actual image format is unsupported; use JPG, JPEG, PNG, or WEBP."
                    )
                if width <= 0 or height <= 0 or width * height > max_pixels:
                    raise ImageValidationError(
                        "Image dimensions are invalid or exceed the safe pixel limit."
                    )
                probe.verify()

            with Image.open(io.BytesIO(raw)) as decoded:
                decoded.load()
                decoded = decoded.copy()
    except ImageValidationError:
        raise
    except (UnidentifiedImageError, OSError, ValueError, Image.DecompressionBombError) as exc:
        raise ImageValidationError("Image is corrupted or cannot be decoded safely.") from exc
    except Image.DecompressionBombWarning as exc:
        raise ImageValidationError("Image exceeds Pillow's safe decoding limit.") from exc

    mime_type, suffix = SUPPORTED_FORMATS[actual_format]
    was_resized = max(width, height) > max_dimension
    if not was_resized:
        return ValidatedImage(path, raw, mime_type, suffix, width, height, False)

    decoded.thumbnail((max_dimension, max_dimension), Image.Resampling.LANCZOS)
    if actual_format == "JPEG" and decoded.mode not in ("RGB", "L"):
        decoded = decoded.convert("RGB")
    output = io.BytesIO()
    save_options = {"quality": 90, "optimize": True} if actual_format in {"JPEG", "WEBP"} else {"optimize": True}
    decoded.save(output, format=actual_format, **save_options)
    resized_width, resized_height = decoded.size
    return ValidatedImage(
        path,
        output.getvalue(),
        mime_type,
        suffix,
        resized_width,
        resized_height,
        True,
    )
