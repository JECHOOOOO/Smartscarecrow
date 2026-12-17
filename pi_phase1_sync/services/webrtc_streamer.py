"""Peer-to-peer WebRTC live video streamer using Firestore for lightweight vanilla-ICE signaling."""
from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone
from fractions import Fraction
import io
from pathlib import Path
import threading
import time
from typing import Any

from firebase_admin import firestore
from services.eagle_eye import touch_viewer_active

DEFAULT_STUN_URLS = [
    'stun:stun.l.google.com:19302',
    'stun:stun1.l.google.com:19302',
    'stun:stun.cloudflare.com:3478',
]

try:
    from aiortc import (  # type: ignore
        RTCConfiguration,
        RTCIceServer,
        RTCPeerConnection,
        RTCSessionDescription,
        VideoStreamTrack,
    )
    from av import VideoFrame  # type: ignore
    import numpy as np  # type: ignore

    WEBRTC_AVAILABLE = True
except Exception:
    RTCConfiguration = None  # type: ignore
    RTCIceServer = None  # type: ignore
    RTCPeerConnection = None  # type: ignore
    RTCSessionDescription = None  # type: ignore
    VideoStreamTrack = object  # type: ignore
    VideoFrame = None  # type: ignore
    np = None  # type: ignore
    WEBRTC_AVAILABLE = False

try:
    import cv2  # type: ignore
except Exception:
    cv2 = None  # type: ignore

try:
    from PIL import Image  # type: ignore
except Exception:
    Image = None  # type: ignore


def is_valid_offer_payload(data: dict[str, Any]) -> bool:
    """Validate that a Firestore webrtc_sessions document is a well-formed offer."""
    if not isinstance(data, dict):
        return False
    if data.get('status') != 'offer':
        return False
    if data.get('offer_type') != 'offer':
        return False
    sdp = data.get('offer_sdp')
    return isinstance(sdp, str) and len(sdp.strip()) >= 50


def _decode_jpeg_to_array(jpeg_bytes: bytes) -> tuple[Any, str] | None:
    if np is None or not jpeg_bytes:
        return None
    if cv2 is not None:
        arr = np.frombuffer(jpeg_bytes, dtype=np.uint8)
        frame = cv2.imdecode(arr, cv2.IMREAD_COLOR)
        if frame is not None:
            return frame, 'bgr24'
    if Image is not None:
        with Image.open(io.BytesIO(jpeg_bytes)) as img:
            rgb = img.convert('RGB')
            return np.asarray(rgb, dtype=np.uint8), 'rgb24'
    return None


if WEBRTC_AVAILABLE:

    class ScarecrowVideoTrack(VideoStreamTrack):  # type: ignore[misc]
        """Streams latest annotated JPEG frame from RAM (/dev/shm) over WebRTC at ~12 FPS."""

        kind = 'video'

        def __init__(
            self,
            project_root: Path,
            *,
            target_fps: int = 12,
            frame_path: Path | None = None,
        ) -> None:
            super().__init__()
            self.project_root = project_root
            self.target_fps = max(1, target_fps)
            self.frame_interval = 1.0 / self.target_fps
            self.frame_path = frame_path
            self._start_mono: float | None = None
            self._next_frame_mono: float = 0.0
            self._last_cache_key: tuple[str, int] | None = None
            self._last_array: Any = None
            self._last_format: str = 'bgr24'
            self._last_viewer_touch: float = 0.0
            self._fallback_array = np.zeros((480, 640, 3), dtype=np.uint8)
            if cv2 is not None:
                cv2.putText(
                    self._fallback_array,
                    'USB CAMERA OFFLINE (/dev/video0)',
                    (75, 245),
                    cv2.FONT_HERSHEY_SIMPLEX,
                    0.85,
                    (220, 220, 220),
                    2,
                    cv2.LINE_AA,
                )

        def _candidate_paths(self) -> list[Path]:
            paths: list[Path] = []
            if self.frame_path is not None:
                paths.append(self.frame_path)
            paths.extend(
                [
                    Path('/dev/shm/scarecrow_live.jpg'),
                    self.project_root / 'live' / 'camera' / 'live.jpg',
                ]
            )
            return paths

        def _load_latest_array(self) -> tuple[Any, str]:
            for candidate in self._candidate_paths():
                try:
                    if not candidate.is_file():
                        continue
                    stat = candidate.stat()
                    cache_key = (str(candidate), stat.st_mtime_ns)
                    if cache_key == self._last_cache_key and self._last_array is not None:
                        return self._last_array, self._last_format
                    raw = candidate.read_bytes()
                    if not raw.startswith(b'\xff\xd8'):
                        continue
                    decoded = _decode_jpeg_to_array(raw)
                    if decoded is not None:
                        self._last_cache_key = cache_key
                        self._last_array, self._last_format = decoded
                        return self._last_array, self._last_format
                except OSError:
                    continue
            if self._last_array is not None:
                return self._last_array, self._last_format
            return self._fallback_array, 'bgr24'

        async def recv(self) -> Any:
            now = time.monotonic()
            if self._start_mono is None:
                self._start_mono = now
                self._next_frame_mono = now
            else:
                self._next_frame_mono += self.frame_interval
                wait = self._next_frame_mono - now
                if wait > 0:
                    await asyncio.sleep(wait)
                else:
                    self._next_frame_mono = time.monotonic()

            if (now - self._last_viewer_touch) >= 2.0:
                touch_viewer_active()
                self._last_viewer_touch = now

            array, fmt = self._load_latest_array()
            video_frame = VideoFrame.from_ndarray(array, format=fmt)
            elapsed = max(0.0, time.monotonic() - self._start_mono)
            video_frame.pts = int(elapsed * 90000)
            video_frame.time_base = Fraction(1, 90000)
            return video_frame


class WebRTCManager:
    """Manages peer-to-peer WebRTC viewer sessions on a dedicated asyncio thread."""

    def __init__(
        self,
        project_root: Path,
        database,
        *,
        device_id: str = 'raspberry-pi-scarecrow-01',
        max_sessions: int = 2,
        max_duration_sec: float = 1800.0,
        frame_path: Path | None = None,
    ) -> None:
        self.project_root = project_root
        self.database = database
        self.device_id = device_id
        self.max_sessions = max(1, max_sessions)
        self.max_duration_sec = max(30.0, max_duration_sec)
        self.frame_path = frame_path
        self.available = WEBRTC_AVAILABLE

        self._lock = threading.Lock()
        self._seen_sessions: set[str] = set()
        self._sessions: dict[str, tuple[Any, float]] = {}
        self._loop: asyncio.AbstractEventLoop | None = None
        self._thread: threading.Thread | None = None

        if self.available:
            self._loop = asyncio.new_event_loop()
            self._thread = threading.Thread(
                target=self._run_loop,
                name='scarecrow-webrtc',
                daemon=True,
            )
            self._thread.start()

    def _run_loop(self) -> None:
        assert self._loop is not None
        asyncio.set_event_loop(self._loop)
        self._loop.run_forever()

    def _delete_session_doc(self, session_id: str) -> None:
        try:
            self.database.collection('webrtc_sessions').document(session_id).delete(timeout=10)
        except Exception:
            pass

    def _mark_session_error(self, session_id: str, error_message: str) -> None:
        try:
            self.database.collection('webrtc_sessions').document(session_id).update(
                {
                    'status': 'error',
                    'error_message': error_message,
                    'answered_at': firestore.SERVER_TIMESTAMP,
                },
                timeout=10,
            )
        except Exception:
            pass

    def handle_offer(self, session_id: str, data: dict[str, Any]) -> bool:
        """Accept a new WebRTC offer document from Firestore."""
        if not session_id or not is_valid_offer_payload(data):
            return False
        with self._lock:
            if session_id in self._seen_sessions:
                return False
            self._seen_sessions.add(session_id)

        if not self.available or self._loop is None:
            self._mark_session_error(session_id, 'aiortc not installed on Pi')
            return False

        offer_sdp = str(data['offer_sdp'])
        offer_type = str(data.get('offer_type', 'offer'))
        asyncio.run_coroutine_threadsafe(
            self._accept_offer(session_id, offer_sdp, offer_type),
            self._loop,
        )
        return True

    async def _close_session(self, session_id: str, *, delete_doc: bool = True) -> None:
        pc = None
        with self._lock:
            entry = self._sessions.pop(session_id, None)
            if entry is not None:
                pc = entry[0]
        if pc is not None:
            try:
                await pc.close()
            except Exception:
                pass
        if delete_doc:
            self._delete_session_doc(session_id)

    async def _accept_offer(self, session_id: str, offer_sdp: str, offer_type: str) -> None:
        # Enforce max concurrent viewer limit by closing oldest session first.
        oldest_ids: list[str] = []
        with self._lock:
            if len(self._sessions) >= self.max_sessions:
                ordered = sorted(self._sessions.items(), key=lambda item: item[1][1])
                excess = len(self._sessions) - self.max_sessions + 1
                oldest_ids = [sid for sid, _ in ordered[:excess]]
        for sid in oldest_ids:
            await self._close_session(sid, delete_doc=True)

        touch_viewer_active()
        config = RTCConfiguration(iceServers=[RTCIceServer(urls=DEFAULT_STUN_URLS)])
        pc = RTCPeerConnection(configuration=config)
        track = ScarecrowVideoTrack(self.project_root, target_fps=12, frame_path=self.frame_path)
        pc.addTrack(track)

        with self._lock:
            self._sessions[session_id] = (pc, time.monotonic())

        async def _delayed_disconnect_check() -> None:
            await asyncio.sleep(6.0)
            if pc.connectionState in ('disconnected', 'failed', 'closed'):
                await self._close_session(session_id, delete_doc=True)

        async def _connect_watchdog() -> None:
            await asyncio.sleep(25.0)
            if pc.connectionState != 'connected':
                print(
                    f'WebRTC session {session_id}: connect timeout (state={pc.connectionState})',
                    flush=True,
                )
                await self._close_session(session_id, delete_doc=True)

        async def _max_duration_guard() -> None:
            await asyncio.sleep(self.max_duration_sec)
            await self._close_session(session_id, delete_doc=True)

        @pc.on('connectionstatechange')
        async def _on_connection_state() -> None:
            state = pc.connectionState
            print(f'WebRTC session {session_id}: connectionState={state}', flush=True)
            if state in ('failed', 'closed'):
                await self._close_session(session_id, delete_doc=True)
            elif state == 'disconnected':
                asyncio.create_task(_delayed_disconnect_check())

        @pc.on('iceconnectionstatechange')
        async def _on_ice_state() -> None:
            state = pc.iceConnectionState
            if state in ('failed', 'closed'):
                await self._close_session(session_id, delete_doc=True)

        @pc.on('datachannel')
        def _on_datachannel(channel) -> None:
            if getattr(channel, 'label', '') != 'detections':
                return

            async def _push_detections() -> None:
                det_path = self.project_root / 'live' / 'camera' / 'detections.json'
                last_text = ''
                while (
                    getattr(channel, 'readyState', '') == 'open'
                    and pc.connectionState != 'closed'
                ):
                    try:
                        if det_path.is_file():
                            text = det_path.read_text(encoding='utf-8')
                            if text and text != last_text:
                                channel.send(text)
                                last_text = text
                    except Exception:
                        pass
                    await asyncio.sleep(0.25)

            if getattr(channel, 'readyState', '') == 'open':
                asyncio.create_task(_push_detections())
            else:
                @channel.on('open')
                def _on_open() -> None:
                    asyncio.create_task(_push_detections())

        try:
            await pc.setRemoteDescription(
                RTCSessionDescription(sdp=offer_sdp, type=offer_type)
            )
            answer = await pc.createAnswer()
            await pc.setLocalDescription(answer)
            local = pc.localDescription
            if local is None or not local.sdp:
                raise RuntimeError('Empty local SDP answer')

            self.database.collection('webrtc_sessions').document(session_id).update(
                {
                    'status': 'answer',
                    'answer_sdp': local.sdp,
                    'answer_type': local.type,
                    'answered_at': firestore.SERVER_TIMESTAMP,
                },
                timeout=15,
            )
            print(f'WebRTC session {session_id}: answer sent to viewer', flush=True)
            asyncio.create_task(_connect_watchdog())
            asyncio.create_task(_max_duration_guard())
        except Exception as exc:
            print(f'WebRTC session {session_id} failed: {type(exc).__name__}', flush=True)
            self._mark_session_error(session_id, type(exc).__name__)
            await self._close_session(session_id, delete_doc=False)

    def cleanup_stale_sessions(self, *, max_age_seconds: float = 300.0) -> int:
        """Delete leftover webrtc_sessions documents older than max_age_seconds."""
        deleted = 0
        cutoff = datetime.now(timezone.utc) - timedelta(seconds=max_age_seconds)
        try:
            docs = (
                self.database.collection('webrtc_sessions')
                .where('device_id', '==', self.device_id)
                .stream()
            )
            for doc in docs:
                data = doc.to_dict() or {}
                created = data.get('created_at')
                if isinstance(created, datetime):
                    if created.tzinfo is None:
                        created = created.replace(tzinfo=timezone.utc)
                    if created < cutoff:
                        doc.reference.delete()
                        deleted += 1
        except Exception:
            pass
        return deleted

    def close(self) -> None:
        if self._loop is None:
            return
        with self._lock:
            session_ids = list(self._sessions.keys())

        async def _shutdown() -> None:
            for sid in session_ids:
                await self._close_session(sid, delete_doc=True)

        try:
            fut = asyncio.run_coroutine_threadsafe(_shutdown(), self._loop)
            fut.result(timeout=5.0)
        except Exception:
            pass
        try:
            self._loop.call_soon_threadsafe(self._loop.stop)
        except Exception:
            pass
        if self._thread is not None:
            self._thread.join(timeout=3.0)
