"""Command-line entry point for Raspberry Pi Phase 1."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from config import ConfigurationError, Settings
from services.firebase_service import (
    FirebaseError,
    FirebaseService,
    queue_failed_analysis,
)
from services.gemini_service import GeminiError, GeminiService
from services.image_service import (
    ImageValidationError,
    validate_image,
    validate_zone_angle,
)
from services.live_publisher import LivePublishError, publish_live_result


PROJECT_ROOT = Path(__file__).resolve().parent


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Validate and classify one rice-field image with Gemini."
    )
    parser.add_argument("--image", help="Path to a JPG, JPEG, PNG, or WEBP image")
    parser.add_argument("--zone", choices=["A", "B", "C", "D"], help="Field zone")
    parser.add_argument("--angle", type=int, help="Camera angle from 0 to 359")
    parser.add_argument(
        "--no-firebase",
        action="store_true",
        help="Run real Gemini analysis without writing to Firebase",
    )
    parser.add_argument(
        "--test-gemini",
        action="store_true",
        help="Run a simple Gemini text connection test",
    )
    parser.add_argument(
        "--publish-live",
        action="store_true",
        help="Publish the validated result and a compressed image for the mobile app",
    )
    return parser


def run(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        settings = Settings.from_env(
            require_gemini=True,
            require_firebase=not args.no_firebase and not args.test_gemini,
        )
        gemini = GeminiService(
            settings.gemini_api_key,
            settings.gemini_model,
            timeout_seconds=settings.gemini_timeout_seconds,
        )

        if args.test_gemini:
            gemini.test_text_connection()
            print("Gemini text connection: OK")
            print(f"Configured model: {settings.gemini_model}")
            return 0

        if args.image is None:
            raise ImageValidationError("--image is required for image analysis.")
        if (args.zone is None) != (args.angle is None):
            raise ImageValidationError(
                "Provide both --zone and --angle, or omit both for an unassigned test image."
            )
        if args.zone is None:
            zone, angle = "UNASSIGNED", -1
        else:
            zone, angle = validate_zone_angle(args.zone, args.angle)
        image = validate_image(
            args.image,
            max_bytes=settings.max_image_bytes,
            max_dimension=settings.max_image_dimension,
            max_pixels=settings.max_image_pixels,
        )
        analysis = gemini.analyze(image)

        live_payload = None
        if args.publish_live:
            live_payload = publish_live_result(
                PROJECT_ROOT / "live",
                image=image,
                analysis=analysis,
                zone=zone,
                camera_angle=angle,
                device_id=settings.device_id,
            )

        if args.no_firebase:
            print("Analysis completed successfully (Firebase disabled)")
            print(json.dumps(analysis, indent=2, ensure_ascii=False))
            if live_payload is not None:
                print(f"Live mobile result: {live_payload['analysis_id']}")
            return 0

        firebase = FirebaseService.from_settings(settings)
        try:
            analysis_id, record = firebase.save_analysis(
                image=image,
                analysis=analysis,
                zone=zone,
                camera_angle=angle,
                device_id=settings.device_id,
                image_directory=PROJECT_ROOT / "stored_images",
            )
        except FirebaseError as exc:
            queue_file = queue_failed_analysis(
                PROJECT_ROOT / "retry_queue",
                image=image,
                analysis=analysis,
                zone=zone,
                camera_angle=angle,
                device_id=settings.device_id,
                error_message=str(exc),
                existing_local_image_path=getattr(exc, "image_path", ""),
            )
            print(f"ERROR: {exc}", file=sys.stderr)
            print(f"Validated Gemini result preserved in retry queue: {queue_file}")
            return 3

        print("Analysis completed successfully")
        print(f"Analysis ID: {analysis_id}")
        print(f"Zone: {zone}")
        print(f"Camera angle: {angle}°")
        print(f"Classification: {analysis['classification']}")
        print(f"Confidence: {analysis['confidence']}%")
        print(f"Reason: {analysis['reason']}")
        print(f"Local image path: {record['local_image_path']}")
        print(f"Image SHA-256: {record['image_sha256']}")
        print("Firestore save status: Saved")
        return 0
    except (
        ConfigurationError,
        ImageValidationError,
        GeminiError,
        FirebaseError,
        LivePublishError,
    ) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    raise SystemExit(run())
