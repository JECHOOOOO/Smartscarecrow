"""Secure environment configuration for Phase 1."""

from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path

from dotenv import load_dotenv


class ConfigurationError(RuntimeError):
    """Raised when required application configuration is missing or invalid."""


@dataclass(frozen=True)
class Settings:
    gemini_api_key: str
    gemini_model: str
    firebase_service_account_path: Path | None
    firebase_project_id: str
    device_id: str
    max_image_bytes: int
    max_image_dimension: int
    max_image_pixels: int
    gemini_timeout_seconds: int

    @classmethod
    def from_env(
        cls,
        *,
        require_gemini: bool = True,
        require_firebase: bool = False,
    ) -> "Settings":
        load_dotenv()

        api_key = os.getenv("GEMINI_API_KEY", "").strip()
        model = os.getenv("GEMINI_MODEL", "").strip()
        service_account_raw = os.getenv("FIREBASE_SERVICE_ACCOUNT_PATH", "").strip()
        project_id = os.getenv("FIREBASE_PROJECT_ID", "").strip()

        if require_gemini and not api_key:
            raise ConfigurationError("GEMINI_API_KEY is missing from .env.")
        if require_gemini and not model:
            raise ConfigurationError(
                "GEMINI_MODEL is missing. Set it to a stable image-capable model "
                "available to your Gemini API key."
            )

        service_account = (
            Path(service_account_raw).expanduser().resolve()
            if service_account_raw
            else None
        )
        if require_firebase:
            missing = []
            if service_account is None:
                missing.append("FIREBASE_SERVICE_ACCOUNT_PATH")
            if not project_id:
                missing.append("FIREBASE_PROJECT_ID")
            if missing:
                raise ConfigurationError(
                    "Missing Firebase configuration: " + ", ".join(missing)
                )
            if service_account is not None and not service_account.is_file():
                raise ConfigurationError(
                    "FIREBASE_SERVICE_ACCOUNT_PATH does not point to a readable file."
                )

        return cls(
            gemini_api_key=api_key,
            gemini_model=model,
            firebase_service_account_path=service_account,
            firebase_project_id=project_id,
            device_id=os.getenv(
                "DEVICE_ID", "raspberry-pi-scarecrow-01"
            ).strip(),
            max_image_bytes=_positive_int("MAX_IMAGE_BYTES", 10 * 1024 * 1024),
            max_image_dimension=_positive_int("MAX_IMAGE_DIMENSION", 4096),
            max_image_pixels=_positive_int("MAX_IMAGE_PIXELS", 40_000_000),
            gemini_timeout_seconds=_positive_int("GEMINI_TIMEOUT_SECONDS", 60),
        )


def _positive_int(name: str, default: int) -> int:
    raw = os.getenv(name, str(default)).strip()
    try:
        value = int(raw)
    except ValueError as exc:
        raise ConfigurationError(f"{name} must be an integer.") from exc
    if value <= 0:
        raise ConfigurationError(f"{name} must be greater than zero.")
    return value
