"""Persistent, credential-safe Firestore report synchronization."""
import argparse
from datetime import datetime
from pathlib import Path
import time

from config import Settings
from services.firebase_service import FirebaseService
from services.cloud_sync import atomic_json, sync_pending

ROOT = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--once', action='store_true')
    args = parser.parse_args()
    settings = Settings.from_env(require_gemini=False, require_firebase=True)
    service = FirebaseService.from_settings(settings)
    while True:
        try:
            status = sync_pending(ROOT, service.database)
            for analysis_id in status['saved_ids']:
                print(f'Firestore saved and verified: {analysis_id}', flush=True)
            if args.once:
                print(f"Project: {status['project_id']} | saved records: {status['synced_records']}", flush=True)
                return 0
        except Exception as exc:
            # Never log raw authentication exceptions or credential contents.
            atomic_json(ROOT / 'live/firebase_status.json', {
                'connected': False,
                'project_id': settings.firebase_project_id,
                'checked_at': datetime.now().astimezone().isoformat(),
                'error_category': type(exc).__name__,
            }, mode=0o644)
            print(f'Firestore sync failed: {type(exc).__name__}; queue retained.', flush=True)
            if args.once:
                return 2
        time.sleep(30)


if __name__ == '__main__':
    raise SystemExit(main())
