# Firestore report sync

Project: `scarecrowapi-9d4ad`; collection: `rice_field_analyses`.
Credential: `/home/rpi/.config/scarecrow/firebase-admin.json`, owner-only mode 600.
The `.env` stores its path, not its private key. Do not commit/download/share it
through the live HTTP directory. No Cloud Storage or billing change is required.

`smart-scarecrow-firebase.service` checks pending reports every 30 seconds.
Each future live image analysis writes a durable `cloud_queue/<analysis_id>.json`.
The worker validates it, creates the Firestore document with the same ID, and
reads it back. Verified files move to `cloud_archive`. On failure the queue is
retained. Neither retry nor app refresh calls Gemini.
When no reports are pending, the worker makes no Firestore request; the exposed
connected flag means last sync succeeded, not a continuous internet heartbeat.

The initial existing report was saved and read-back verified on 2026-09-17:
`dbb29edf8d984c25891a14eeb6a448b6` (HEALTHY, 95%). Original analysis time is
preserved; `saved_at` is a Firestore server timestamp. Capture time is unknown
for test uploads, so `captured_at` is null. Images are local, not cloud uploads.
Older results without archived JSON have not been reconstructed or invented.

`live/history.json` exposes the latest 500 archived reports to the mobile app.
AI history survives restart; the mobile phone must still reach the Pi to fetch
it and images. Environmental snapshots and treatment events are not yet synced.
Images are now retained; monitor free disk space and establish a retention
policy before unattended long-term use.

Checks:

```bash
systemctl status smart-scarecrow-firebase.service --no-pager
journalctl -u smart-scarecrow-firebase.service -n 20 --no-pager
cd /home/rpi/smart-scarecrow-phase1
.venv/bin/python sync_firebase.py --once
```

The last command is idempotent and does not run image analysis.

Console: https://console.firebase.google.com/project/scarecrowapi-9d4ad/firestore/databases/-default-/data
