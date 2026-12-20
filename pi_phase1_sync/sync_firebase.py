"""Persistent, credential-safe Firestore report sync, device state, and command listener."""
import argparse
from datetime import datetime
from pathlib import Path
import threading
import time

from config import Settings
from services.cloud_sync import (
    atomic_json,
    process_device_command,
    publish_device_state,
    sync_pending,
)
from services.firebase_service import FirebaseService
from services.telemetry_store import read_telemetry_dict, telemetry_change_significant
from services.webrtc_streamer import WebRTCManager

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--once', action='store_true')
    args = parser.parse_args()
    settings = Settings.from_env(require_gemini=False, require_firebase=True)
    service = FirebaseService.from_settings(settings)

    if args.once:
        try:
            status = sync_pending(ROOT, service.database)
            publish_device_state(
                ROOT,
                service.database,
                device_id=settings.device_id,
                include_frame=True,
            )
            for analysis_id in status['saved_ids']:
                print(f'Firestore saved and verified: {analysis_id}', flush=True)
            print(
                f"Project: {status['project_id']} | saved records: {status['synced_records']}",
                flush=True,
            )
            return 0
        except Exception as exc:
            atomic_json(
                ROOT / 'live/firebase_status.json',
                {
                    'connected': False,
                    'project_id': settings.firebase_project_id,
                    'checked_at': datetime.now().astimezone().isoformat(),
                    'error_category': type(exc).__name__,
                },
                mode=0o644,
            )
            print(f'Firestore sync failed: {type(exc).__name__}; queue retained.', flush=True)
            return 2

    state_lock = threading.Lock()
    live_until = 0.0
    force_state_push = True

    def on_command_snapshot(col_snapshot, changes, _read_time):
        nonlocal live_until, force_state_push
        for change in changes:
            if change.type.name not in ('ADDED', 'MODIFIED'):
                continue
            doc = change.document
            data = doc.to_dict() or {}
            if data.get('status') != 'pending':
                continue
            if data.get('device_id') != settings.device_id:
                continue
            try:
                ok, msg, extend_live = process_device_command(
                    ROOT,
                    service.database,
                    doc.id,
                    data,
                )
                print(f'Command {doc.id} ({data.get("type")}): ok={ok} - {msg}', flush=True)
                with state_lock:
                    if extend_live:
                        live_until = max(live_until, time.monotonic() + 60.0)
                    force_state_push = True
            except Exception as exc:
                print(f'Command {doc.id} handling error: {type(exc).__name__}', flush=True)

    command_query = (
        service.database.collection('device_commands')
        .where('device_id', '==', settings.device_id)
        .where('status', '==', 'pending')
    )
    watch = command_query.on_snapshot(on_command_snapshot)

    webrtc_manager = WebRTCManager(
        ROOT,
        service.database,
        device_id=settings.device_id,
    )
    try:
        removed = webrtc_manager.cleanup_stale_sessions()
        if removed:
            print(f'Cleaned up {removed} stale WebRTC session doc(s).', flush=True)
    except Exception:
        pass

    def on_webrtc_snapshot(col_snapshot, changes, _read_time):
        for change in changes:
            if change.type.name not in ('ADDED', 'MODIFIED'):
                continue
            doc = change.document
            data = doc.to_dict() or {}
            if data.get('status') != 'offer':
                continue
            if data.get('device_id') != settings.device_id:
                continue
            try:
                webrtc_manager.handle_offer(doc.id, data)
            except Exception as exc:
                print(f'WebRTC offer {doc.id} error: {type(exc).__name__}', flush=True)

    webrtc_query = (
        service.database.collection('webrtc_sessions')
        .where('device_id', '==', settings.device_id)
        .where('status', '==', 'offer')
    )
    webrtc_watch = webrtc_query.on_snapshot(on_webrtc_snapshot)

    last_report_sync = 0.0
    last_latest_mtime_ns = -1
    latest_json_path = ROOT / 'live/latest.json'
    telemetry_json_path = ROOT / 'live/telemetry.json'
    last_telemetry_mtime_ns = -1
    last_pushed_telemetry: dict | None = None
    last_state_push = 0.0
    webrtc_status = 'ACTIVE (aiortc)' if webrtc_manager.available else 'STANDBY (install aiortc)'
    print(
        f'Firestore sync & command listener started for {settings.device_id} | WebRTC: {webrtc_status}',
        flush=True,
    )

    try:
        while True:
            now = time.monotonic()
            latest_changed = False
            try:
                if latest_json_path.is_file():
                    mtime_ns = latest_json_path.stat().st_mtime_ns
                    if mtime_ns != last_latest_mtime_ns:
                        latest_changed = True
                        last_latest_mtime_ns = mtime_ns
            except OSError:
                pass

            if latest_changed or (now - last_report_sync) >= 30.0:
                try:
                    status = sync_pending(ROOT, service.database)
                    for analysis_id in status['saved_ids']:
                        print(f'Firestore saved and verified: {analysis_id}', flush=True)
                except Exception as exc:
                    atomic_json(
                        ROOT / 'live/firebase_status.json',
                        {
                            'connected': False,
                            'project_id': settings.firebase_project_id,
                            'checked_at': datetime.now().astimezone().isoformat(),
                            'error_category': type(exc).__name__,
                        },
                        mode=0o644,
                    )
                    print(
                        f'Firestore sync failed: {type(exc).__name__}; queue retained.',
                        flush=True,
                    )
                last_report_sync = now

            telemetry_changed = False
            try:
                if telemetry_json_path.is_file():
                    t_mtime_ns = telemetry_json_path.stat().st_mtime_ns
                    if t_mtime_ns != last_telemetry_mtime_ns:
                        last_telemetry_mtime_ns = t_mtime_ns
                        curr_telemetry = read_telemetry_dict(telemetry_json_path)
                        if (
                            telemetry_change_significant(last_pushed_telemetry, curr_telemetry)
                            and (now - last_state_push) >= 15.0
                        ):
                            telemetry_changed = True
            except OSError:
                pass

            with state_lock:
                is_live_window = now < live_until
                should_force = force_state_push or telemetry_changed
                force_state_push = False

            interval = 2.5 if is_live_window else 60.0
            if should_force or (now - last_state_push) >= interval:
                try:
                    state_doc = publish_device_state(
                        ROOT,
                        service.database,
                        device_id=settings.device_id,
                        include_frame=True,
                    )
                    if isinstance(state_doc.get('telemetry'), dict):
                        last_pushed_telemetry = dict(state_doc['telemetry'])
                except Exception as exc:
                    print(f'Device state publish error: {type(exc).__name__}', flush=True)
                last_state_push = now

            time.sleep(1.0)
    finally:
        watch.unsubscribe()
        webrtc_watch.unsubscribe()
        webrtc_manager.close()


if __name__ == '__main__':
    raise SystemExit(main())
