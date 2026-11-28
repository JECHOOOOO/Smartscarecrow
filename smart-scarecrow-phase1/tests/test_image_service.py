from pathlib import Path

import pytest
from PIL import Image

from services.image_service import (
    ImageValidationError,
    validate_image,
    validate_zone_angle,
)


@pytest.mark.parametrize(
    ("zone", "angle"),
    [("A", 0), ("A", 90), ("B", 91), ("B", 180), ("C", 181), ("C", 270), ("D", 271), ("D", 359)],
)
def test_valid_zone_angles(zone, angle):
    assert validate_zone_angle(zone, angle) == (zone, angle)


@pytest.mark.parametrize(("zone", "angle"), [("A", 91), ("B", 90), ("C", 359), ("D", 0)])
def test_invalid_zone_angles(zone, angle):
    with pytest.raises(ImageValidationError):
        validate_zone_angle(zone, angle)


def test_validates_actual_image_and_resizes(tmp_path: Path):
    path = tmp_path / "misleading.jpg"
    Image.new("RGB", (1000, 500), "green").save(path, format="PNG")
    result = validate_image(path, max_dimension=400)
    assert result.mime_type == "image/png"
    assert result.was_resized is True
    assert result.width == 400


def test_rejects_corrupt_image(tmp_path: Path):
    path = tmp_path / "bad.jpg"
    path.write_bytes(b"not an image")
    with pytest.raises(ImageValidationError):
        validate_image(path)


def test_rejects_unsupported_actual_format(tmp_path: Path):
    path = tmp_path / "fake.jpg"
    Image.new("RGB", (10, 10)).save(path, format="GIF")
    with pytest.raises(ImageValidationError):
        validate_image(path)


def test_rejects_size_limit(tmp_path: Path):
    path = tmp_path / "large.png"
    path.write_bytes(b"x" * 101)
    with pytest.raises(ImageValidationError):
        validate_image(path, max_bytes=100)
