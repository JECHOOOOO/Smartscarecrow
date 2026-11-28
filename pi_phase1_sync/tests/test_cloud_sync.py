import json
from unittest.mock import MagicMock
import pytest
from services.cloud_sync import build_cloud_record, sync_pending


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
    with pytest.raises(ValueError):
        build_cloud_record(invalid)
    invalid = payload()
    invalid['is_rice_field'] = False
    with pytest.raises(RuntimeError):
        build_cloud_record(invalid)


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
    with pytest.raises(TimeoutError):
        sync_pending(tmp_path, database)
    assert len(list((tmp_path / 'cloud_queue').glob('*.json'))) == 1
