"""Unit tests for WebRTC signaling validation, graceful fallback, and stale cleanup."""
from datetime import datetime, timedelta, timezone
from pathlib import Path

from services import webrtc_streamer
from services.webrtc_streamer import WebRTCManager, is_valid_offer_payload


class _FakeDocRef:
    def __init__(self, store: dict, doc_id: str) -> None:
        self._store = store
        self._doc_id = doc_id

    def update(self, payload: dict, timeout: int = 10) -> None:
        self._store.setdefault(self._doc_id, {}).update(payload)

    def delete(self, timeout: int = 10) -> None:
        self._store.pop(self._doc_id, None)


class _FakeDocSnap:
    def __init__(self, store: dict, doc_id: str, data: dict) -> None:
        self.id = doc_id
        self._data = data
        self.reference = _FakeDocRef(store, doc_id)

    def to_dict(self) -> dict:
        return dict(self._data)


class _FakeQuery:
    def __init__(self, store: dict, device_id: str) -> None:
        self._store = store
        self._device_id = device_id

    def stream(self):
        return [
            _FakeDocSnap(self._store, doc_id, data)
            for doc_id, data in list(self._store.items())
            if data.get('device_id') == self._device_id
        ]


class _FakeCollection:
    def __init__(self, store: dict) -> None:
        self._store = store

    def document(self, doc_id: str) -> _FakeDocRef:
        return _FakeDocRef(self._store, doc_id)

    def where(self, field: str, op: str, value: str) -> _FakeQuery:
        return _FakeQuery(self._store, value)


class _FakeDatabase:
    def __init__(self, initial: dict | None = None) -> None:
        self.sessions = dict(initial or {})

    def collection(self, name: str) -> _FakeCollection:
        assert name == 'webrtc_sessions'
        return _FakeCollection(self.sessions)


def test_is_valid_offer_payload_checks_required_fields() -> None:
    valid_sdp = 'v=0\r\no=- 12345 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
    assert is_valid_offer_payload(
        {'status': 'offer', 'offer_type': 'offer', 'offer_sdp': valid_sdp}
    )
    assert not is_valid_offer_payload(
        {'status': 'answer', 'offer_type': 'offer', 'offer_sdp': valid_sdp}
    )
    assert not is_valid_offer_payload(
        {'status': 'offer', 'offer_type': 'offer', 'offer_sdp': 'too-short'}
    )
    assert not is_valid_offer_payload({})


def test_webrtc_manager_graceful_when_aiortc_missing(tmp_path: Path) -> None:
    prev = webrtc_streamer.WEBRTC_AVAILABLE
    webrtc_streamer.WEBRTC_AVAILABLE = False
    try:
        db = _FakeDatabase({'sess-1': {'status': 'offer'}})
        manager = WebRTCManager(tmp_path, db, device_id='raspberry-pi-scarecrow-01')
        assert manager.available is False
        valid_sdp = 'v=0\r\no=- 12345 2 IN IP4 127.0.0.1\r\ns=-\r\nt=0 0\r\nm=video 9 UDP/TLS/RTP/SAVPF 96\r\n'
        handled = manager.handle_offer(
            'sess-1',
            {'status': 'offer', 'offer_type': 'offer', 'offer_sdp': valid_sdp},
        )
        assert handled is False
        assert db.sessions['sess-1']['status'] == 'error'
        assert 'aiortc' in db.sessions['sess-1']['error_message']
        manager.close()
    finally:
        webrtc_streamer.WEBRTC_AVAILABLE = prev


def test_cleanup_stale_sessions_removes_old_and_keeps_recent(tmp_path: Path) -> None:
    now = datetime.now(timezone.utc)
    db = _FakeDatabase(
        {
            'old-1': {
                'device_id': 'raspberry-pi-scarecrow-01',
                'created_at': now - timedelta(minutes=10),
            },
            'fresh-1': {
                'device_id': 'raspberry-pi-scarecrow-01',
                'created_at': now - timedelta(seconds=30),
            },
        }
    )
    prev = webrtc_streamer.WEBRTC_AVAILABLE
    webrtc_streamer.WEBRTC_AVAILABLE = False
    try:
        manager = WebRTCManager(tmp_path, db, device_id='raspberry-pi-scarecrow-01')
        removed = manager.cleanup_stale_sessions(max_age_seconds=300.0)
        assert removed == 1
        assert 'old-1' not in db.sessions
        assert 'fresh-1' in db.sessions
        manager.close()
    finally:
        webrtc_streamer.WEBRTC_AVAILABLE = prev
