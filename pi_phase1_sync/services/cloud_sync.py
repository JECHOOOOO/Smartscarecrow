"""Synchronize validated Pi reports, device state, and remote commands with Firestore."""
from __future__ import annotations

import base64
from datetime import datetime, timezone
import io
import json
import os
from pathlib import Path
import re
import time
from typing import Any

from firebase_admin import firestore
from google.api_core.exceptions import AlreadyExists
from services.gemini_service import parse_and_validate_response

ALLOWED_COMMAND_TYPES = {
    'capture_analyze',
    'upload_analyze',
    'cloud_stream_ping',
}


def encode_jpeg_base64(
    image_bytes: bytes,
    *,
    max_dim: int = 640,
    quality: int = 65,
    max_b64_chars: int = 120_000,
) -> str:
    """Compress an image to a compact JPEG base64 thumbnail safe for Firestore docs."""
    if not image_bytes:
        return ''
    try:
        from PIL import Image

        with Image.open(io.BytesIO(image_bytes)) as img:
            img.load()
            img.thumbnail((max_dim, max_dim), Image.Resampling.LANCZOS)
            if img.mode != 'RGB':
                img = img.convert('RGB')
            out = io.BytesIO()
            img.save(out, format='JPEG', quality=quality, optimize=True)
            encoded = base64.b64encode(out.getvalue()).decode('ascii')
            if len(encoded) <= max_b64_chars:
                return encoded
            # Retry once with lower quality if still above target size.
            out = io.BytesIO()
            img.save(out, format='JPEG', quality=max(35, quality - 20), optimize=True)
            encoded = base64.b64encode(out.getvalue()).decode('ascii')
            return encoded if len(encoded) <= max_b64_chars else ''
    except Exception:
        return ''


def build_cloud_record(payload: dict, *, project_root: Path | None = None) -> dict:
    analysis_id = payload.get('analysis_id', '')
    if not isinstance(analysis_id, str) or not re.fullmatch(r'[a-f0-9]{32}', analysis_id):
        raise ValueError('Unsafe or missing analysis ID.')
    fields = ('is_rice_field', 'classification', 'confidence', 'reason', 'visible_evidence')
    validated = parse_and_validate_response(json.dumps({key: payload[key] for key in fields}))
    analyzed_at = datetime.fromisoformat(payload['analyzed_at'])
    if analyzed_at.tzinfo is None:
        raise ValueError('Analysis timestamp requires a timezone.')
    image_path = payload['image_path']
    if image_path != f'images/{analysis_id}.jpg':
        raise ValueError('Unexpected local image path.')

    preview_b64 = ''
    if project_root is not None:
        local_img = project_root / 'live' / image_path
        if local_img.is_file():
            try:
                preview_b64 = encode_jpeg_base64(local_img.read_bytes())
            except OSError:
                preview_b64 = ''

    return {
        'analysis_id': analysis_id,
        'device_id': payload.get('device_id', 'raspberry-pi-scarecrow-01'),
        'zone': payload.get('zone', 'UNASSIGNED'),
        'camera_angle': payload.get('camera_angle', -1),
        **validated,
        'local_image_path': f'live/{image_path}',
        'firebase_image_path': '',
        'image_download_url': '',
        'preview_jpeg_base64': preview_b64,
        'image_storage': 'raspberry_pi_local',
        'captured_at': None,  # Test uploads do not provide verified capture time.
        'analyzed_at': analyzed_at,
        'saved_at': firestore.SERVER_TIMESTAMP,
        'source': 'raspberry_pi_test_upload',
        'status': 'completed',
    }


def atomic_json(path: Path, payload: dict | list, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding='utf-8')
    os.chmod(temporary, mode)
    temporary.replace(path)


def _read_json_dict(path: Path) -> dict[str, Any]:
    if not path.is_file():
        return {}
    try:
        loaded = json.loads(path.read_text(encoding='utf-8'))
        return loaded if isinstance(loaded, dict) else {}
    except (OSError, json.JSONDecodeError):
        return {}


def publish_device_state(
    project_root: Path,
    database,
    *,
    device_id: str = 'raspberry-pi-scarecrow-01',
    include_frame: bool = True,
    frame_path: Path | None = None,
) -> dict[str, Any]:
    """Publish Pi heartbeat, telemetry, detections, and compact live frame to Firestore."""
    live_dir = project_root / 'live'
    telemetry = _read_json_dict(live_dir / 'telemetry.json')
    detections = _read_json_dict(live_dir / 'camera' / 'detections.json')

    live_frame_b64 = ''
    live_frame_at = ''
    if include_frame:
        candidates = []
        if frame_path is not None:
            candidates.append(frame_path)
        candidates.extend([Path('/dev/shm/scarecrow_live.jpg'), live_dir / 'camera' / 'live.jpg'])
        for candidate in candidates:
            if candidate.is_file():
                try:
                    stat = candidate.stat()
                    if (time.time() - stat.st_mtime) <= 15.0:
                        raw = candidate.read_bytes()
                        if raw.startswith(b'\xff\xd8'):
                            live_frame_b64 = encode_jpeg_base64(
                                raw,
                                max_dim=480,
                                quality=55,
                                max_b64_chars=90_000,
                            )
                            live_frame_at = datetime.fromtimestamp(
                                stat.st_mtime,
                                tz=timezone.utc,
                            ).isoformat()
                            break
                except OSError:
                    continue

    now_iso = datetime.now(timezone.utc).isoformat()
    state_doc: dict[str, Any] = {
        'device_id': device_id,
        'pi_online': True,
        'heartbeat_at': firestore.SERVER_TIMESTAMP,
        'heartbeat_iso': now_iso,
        'camera_online': bool(telemetry.get('camera_online', False)),
        'telemetry': telemetry,
        'detections': detections,
        'live_frame_jpeg_base64': live_frame_b64,
        'live_frame_at': live_frame_at,
    }
    database.collection('device_state').document(device_id).set(
        state_doc,
        merge=True,
        timeout=15,
    )
    return state_doc


def process_device_command(
    project_root: Path,
    database,
    doc_id: str,
    data: dict[str, Any],
    *,
    frame_path: Path | None = None,
) -> tuple[bool, str, bool]:
    """Execute one pending Cloud-to-Pi command safely (never allows spray commands)."""
    if not isinstance(data, dict) or data.get('status') != 'pending':
        return False, 'Command is not pending.', False

    cmd_type = str(data.get('type', '')).strip()
    extend_live = False
    ok = False
    message = 'Unsupported or disallowed command type.'

    if cmd_type not in ALLOWED_COMMAND_TYPES:
        ok = False
        message = f'Disallowed command type: {cmd_type or "empty"}'
    elif cmd_type == 'cloud_stream_ping':
        ok = True
        extend_live = True
        message = 'Cloud live view extended for 60s.'
    elif cmd_type == 'capture_analyze':
        from live_server import capture_latest_frame

        ok, payload, _ = capture_latest_frame(
            project_root / 'live',
            project_root / 'test_images',
            frame_path=frame_path,
        )
        message = str(payload.get('message') or payload.get('error') or 'Capture processed.')
    elif cmd_type == 'upload_analyze':
        from live_server import MAX_UPLOAD_BYTES, save_uploaded_image

        b64_data = data.get('image_base64')
        if not isinstance(b64_data, str) or not b64_data.strip():
            ok = False
            message = 'Missing image_base64 payload.'
        else:
            try:
                raw_bytes = base64.b64decode(b64_data, validate=True)
            except Exception:
                raw_bytes = b''
            if not raw_bytes or len(raw_bytes) > MAX_UPLOAD_BYTES:
                ok = False
                message = 'Invalid or oversized base64 image payload.'
            else:
                ok, payload, _ = save_uploaded_image(
                    project_root / 'test_images',
                    raw_bytes,
                )
                message = str(
                    payload.get('message') or payload.get('error') or 'Upload processed.'
                )

    database.collection('device_commands').document(doc_id).update(
        {
            'status': 'completed' if ok else 'failed',
            'result_message': message,
            'processed_at': firestore.SERVER_TIMESTAMP,
        },
        timeout=15,
    )
    return ok, message, extend_live


def sync_pending(project_root: Path, database) -> dict:
    queue = project_root / 'cloud_queue'
    archive = project_root / 'cloud_archive'
    queue.mkdir(parents=True, exist_ok=True, mode=0o700)
    archive.mkdir(parents=True, exist_ok=True, mode=0o700)
    latest = project_root / 'live/latest.json'
    if latest.exists():
        payload = json.loads(latest.read_text(encoding='utf-8'))
        record = build_cloud_record(payload, project_root=project_root)
        name = record['analysis_id'] + '.json'
        if not (archive / name).exists() and not (queue / name).exists():
            atomic_json(queue / name, payload)

    saved = []
    for path in sorted(queue.glob('*.json')):
        payload = json.loads(path.read_text(encoding='utf-8'))
        record = build_cloud_record(payload, project_root=project_root)
        if path.stem != record['analysis_id']:
            raise ValueError('Queue filename does not match report ID.')
        reference = database.collection('rice_field_analyses').document(record['analysis_id'])
        try:
            reference.create(record, timeout=15, retry=None)
        except AlreadyExists:
            pass  # Stable document IDs prevent duplicate writes on retry.
        snapshot = reference.get(timeout=15, retry=None)
        stored = snapshot.to_dict() if snapshot.exists else None
        compared = ('analysis_id', 'classification', 'confidence', 'is_rice_field',
                    'reason', 'visible_evidence', 'device_id', 'zone', 'camera_angle',
                    'local_image_path', 'analyzed_at')
        if stored is None or any(stored.get(key) != record[key] for key in compared):
            raise ValueError('Firestore read-back verification failed.')
        path.replace(archive / path.name)
        saved.append(record['analysis_id'])

    history = [json.loads(path.read_text(encoding='utf-8')) for path in archive.glob('*.json')]
    history.sort(key=lambda item: item['analyzed_at'], reverse=True)
    atomic_json(project_root / 'live/history.json', history[:500], mode=0o644)
    status = {
        'connected': True,
        'project_id': database.project,
        'collection': 'rice_field_analyses',
        'synced_records': len(history),
        'pending_records': len(list(queue.glob('*.json'))),
        'checked_at': datetime.now().astimezone().isoformat(),
        'saved_ids': saved,
    }
    atomic_json(project_root / 'live/firebase_status.json', status, mode=0o644)
    return status
