import base64
import json
from unittest.mock import MagicMock

from services.cloud_sync import (
    build_cloud_record,
    encode_jpeg_base64,
    process_device_command,
    publish_device_state,
    sync_pending,
)


def payload():
    analysis_id = 'a' * 32
    return {
        'analysis_id': analysis_id, 'device_id': 'pi-test', 'zone': 'UNASSIGNED',
        'camera_angle': -1, 'is_rice_field': True, 'classification': 'HEALTHY',
        'confidence': 95, 'reason': 'Green upright rice.',
        'visible_evidence': ['Green rice'],
        'image_path': f'images/{analysis_id}.jpg',
        'analyzed_at': '2026-09-15T16:04:52+00:00',
    }


def test_record_preserves_analysis_and_does_not_claim_cloud_image():
    record = build_cloud_record(payload())
    assert record['classification'] == 'HEALTHY'
    assert record['image_storage'] == 'raspberry_pi_local'
    assert record['image_download_url'] == ''
    assert record['captured_at'] is None


def test_rejects_unsafe_id_and_contradictory_result():
    invalid = payload()
    invalid['analysis_id'] = '../unsafe'
    try:
        build_cloud_record(invalid)
        raise AssertionError('Expected ValueError')
    except ValueError:
        pass
    invalid = payload()
    invalid['is_rice_field'] = False
    try:
        build_cloud_record(invalid)
        raise AssertionError('Expected RuntimeError')
    except RuntimeError:
        pass


def test_success_requires_readback_and_archives_queue(tmp_path):
    (tmp_path / 'live').mkdir()
    data = payload()
    (tmp_path / 'live/latest.json').write_text(json.dumps(data))
    database = MagicMock()
    database.project = 'test-project'
    reference = database.collection.return_value.document.return_value
    snapshot = reference.get.return_value
    snapshot.exists = True
    snapshot.to_dict.return_value = build_cloud_record(data)
    status = sync_pending(tmp_path, database)
    assert status['synced_records'] == 1
    assert (tmp_path / 'cloud_archive' / (data['analysis_id'] + '.json')).exists()
    assert not list((tmp_path / 'cloud_queue').glob('*.json'))
    sync_pending(tmp_path, database)
    assert reference.create.call_count == 1


def test_failed_write_keeps_queue(tmp_path):
    (tmp_path / 'live').mkdir()
    (tmp_path / 'live/latest.json').write_text(json.dumps(payload()))
    database = MagicMock()
    database.collection.return_value.document.return_value.create.side_effect = TimeoutError()
    try:
        sync_pending(tmp_path, database)
        raise AssertionError('Expected TimeoutError')
    except TimeoutError:
        pass
    assert len(list((tmp_path / 'cloud_queue').glob('*.json'))) == 1


def test_publish_device_state_writes_telemetry_and_detections(tmp_path):
    (tmp_path / 'live' / 'camera').mkdir(parents=True)
    (tmp_path / 'live' / 'telemetry.json').write_text(
        json.dumps({'camera_online': True, 'readings_at': '2026-12-16T14:00:00+00:00'})
    )
    (tmp_path / 'live' / 'camera' / 'detections.json').write_text(
        json.dumps({'detector_ready': True, 'top_label': 'FIELD', 'top_confidence': 100})
    )
    database = MagicMock()
    state = publish_device_state(
        tmp_path,
        database,
        device_id='raspberry-pi-scarecrow-01',
        include_frame=False,
    )
    assert state['pi_online'] is True
    assert state['camera_online'] is True
    assert state['detections']['top_label'] == 'FIELD'
    database.collection.assert_called_with('device_state')


def test_process_device_command_handles_allowed_and_rejects_spray(tmp_path):
    (tmp_path / 'live' / 'camera').mkdir(parents=True)
    frame_path = tmp_path / 'live' / 'camera' / 'live.jpg'
    valid_jpeg = b'\xff\xd8\xff\xe0' + b'\x00' * 512 + b'\xff\xd9'
    frame_path.write_bytes(valid_jpeg)
    database = MagicMock()

    # 1. cloud_stream_ping
    ok, _, extend = process_device_command(
        tmp_path,
        database,
        'cmd-ping',
        {'status': 'pending', 'type': 'cloud_stream_ping'},
    )
    assert ok is True
    assert extend is True

    # 2. capture_analyze
    ok, _, _ = process_device_command(
        tmp_path,
        database,
        'cmd-cap',
        {'status': 'pending', 'type': 'capture_analyze'},
        frame_path=frame_path,
    )
    assert ok is True
    assert len(list((tmp_path / 'test_images').glob('capture_*.jpg'))) == 1

    # 3. upload_analyze
    ok, _, _ = process_device_command(
        tmp_path,
        database,
        'cmd-up',
        {
            'status': 'pending',
            'type': 'upload_analyze',
            'image_base64': base64.b64encode(valid_jpeg).decode('ascii'),
        },
    )
    assert ok is True
    assert len(list((tmp_path / 'test_images').glob('upload_*.jpg'))) == 1

    # 4. Disallowed spray command MUST be rejected
    ok, msg, _ = process_device_command(
        tmp_path,
        database,
        'cmd-spray',
        {'status': 'pending', 'type': 'spray'},
    )
    assert ok is False
    assert 'disallowed' in msg.lower()
    assert encode_jpeg_base64(b'') == ''
