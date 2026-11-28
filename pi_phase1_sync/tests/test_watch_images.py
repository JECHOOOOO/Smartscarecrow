from pathlib import Path
import os
import time

import watch_images


def make_old(path: Path, contents: bytes) -> None:
    path.write_bytes(contents)
    old = time.time() - 10
    os.utime(path, (old, old))


def test_first_start_records_existing_without_processing(tmp_path: Path) -> None:
    image_dir = tmp_path / "images"
    image_dir.mkdir()
    make_old(image_dir / "existing.jpg", b"existing")
    calls = []

    results = watch_images.process_once(
        image_dir,
        tmp_path / "state.json",
        daily_limit=200,
        minimum_age_seconds=0,
        runner=lambda path: (calls.append(path) or 0, "ok"),
    )

    assert results == []
    assert calls == []


def test_new_image_is_processed_only_once(tmp_path: Path) -> None:
    image_dir = tmp_path / "images"
    image_dir.mkdir()
    state_path = tmp_path / "state.json"
    watch_images.process_once(image_dir, state_path, daily_limit=200)
    make_old(image_dir / "new.png", b"new-image")
    calls = []
    runner = lambda path: (calls.append(path.name) or 0, "published")

    first = watch_images.process_once(
        image_dir,
        state_path,
        daily_limit=200,
        minimum_age_seconds=0,
        runner=runner,
    )
    second = watch_images.process_once(
        image_dir,
        state_path,
        daily_limit=200,
        minimum_age_seconds=0,
        runner=runner,
    )

    assert first == [("new.png", "completed")]
    assert second == []
    assert calls == ["new.png"]


def test_duplicate_content_is_skipped(tmp_path: Path) -> None:
    image_dir = tmp_path / "images"
    image_dir.mkdir()
    state_path = tmp_path / "state.json"
    watch_images.process_once(image_dir, state_path, daily_limit=200)
    make_old(image_dir / "first.jpg", b"same-image")
    calls = []
    runner = lambda path: (calls.append(path.name) or 0, "published")
    watch_images.process_once(
        image_dir,
        state_path,
        daily_limit=200,
        minimum_age_seconds=0,
        runner=runner,
    )
    make_old(image_dir / "copy.jpeg", b"same-image")

    result = watch_images.process_once(
        image_dir,
        state_path,
        daily_limit=200,
        minimum_age_seconds=0,
        runner=runner,
    )

    assert result == [("copy.jpeg", "duplicate_skipped")]
    assert calls == ["first.jpg"]


def test_daily_limit_prevents_another_request(tmp_path: Path) -> None:
    image_dir = tmp_path / "images"
    image_dir.mkdir()
    state_path = tmp_path / "state.json"
    watch_images.process_once(image_dir, state_path, daily_limit=1)
    make_old(image_dir / "one.webp", b"one")
    calls = []
    runner = lambda path: (calls.append(path.name) or 0, "published")
    watch_images.process_once(
        image_dir,
        state_path,
        daily_limit=1,
        minimum_age_seconds=0,
        runner=runner,
    )
    make_old(image_dir / "two.webp", b"two")

    result = watch_images.process_once(
        image_dir,
        state_path,
        daily_limit=1,
        minimum_age_seconds=0,
        runner=runner,
    )

    assert result == [("two.webp", "daily_limit_reached")]
    assert calls == ["one.webp"]
