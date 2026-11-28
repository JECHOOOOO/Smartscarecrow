"""Synchronize validated Pi reports to Firestore without invoking Gemini."""
from __future__ import annotations

from datetime import datetime
import json
import os
from pathlib import Path
import re

from firebase_admin import firestore
from google.api_core.exceptions import AlreadyExists
from services.gemini_service import parse_and_validate_response


def build_cloud_record(payload: dict) -> dict:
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
    return {
        'analysis_id': analysis_id,
        'device_id': payload.get('device_id', 'raspberry-pi-scarecrow-01'),
        'zone': payload.get('zone', 'UNASSIGNED'),
        'camera_angle': payload.get('camera_angle', -1),
        **validated,
        'local_image_path': f'live/{image_path}',
        'firebase_image_path': '',
        'image_download_url': '',
        'image_storage': 'raspberry_pi_local',
        'captured_at': None,  # Test uploads do not provide verified capture time.
        'analyzed_at': analyzed_at,
        'saved_at': firestore.SERVER_TIMESTAMP,
        'source': 'raspberry_pi_test_upload',
        'status': 'completed',
    }


def atomic_json(path: Path, payload: dict, mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + '.tmp')
    temporary.write_text(json.dumps(payload, indent=2, ensure_ascii=False), encoding='utf-8')
    os.chmod(temporary, mode)
    temporary.replace(path)


def sync_pending(project_root: Path, database) -> dict:
    queue = project_root / 'cloud_queue'
    archive = project_root / 'cloud_archive'
    queue.mkdir(parents=True, exist_ok=True, mode=0o700)
    archive.mkdir(parents=True, exist_ok=True, mode=0o700)
    latest = project_root / 'live/latest.json'
    if latest.exists():
        payload = json.loads(latest.read_text(encoding='utf-8'))
        record = build_cloud_record(payload)
        name = record['analysis_id'] + '.json'
        if not (archive / name).exists() and not (queue / name).exists():
            atomic_json(queue / name, payload)

    saved = []
    for path in sorted(queue.glob('*.json')):
        payload = json.loads(path.read_text(encoding='utf-8'))
        record = build_cloud_record(payload)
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
