# Monitoring app 1.4.1

Background green saturation is increased. Headers use dark emerald/teal with
explicit white title text, no scrolled-under tint, and a larger gold-logo badge.
White content cards preserve readability over the stronger green background.

All four pages use the shared NatureScaffold: emerald/teal rounded header,
mint gradients, low-opacity botanical shapes, white rounded cards and a rounded
bottom navigation container. The user-supplied gold mark is used unchanged for
the header and Android launcher icon. Reference artwork is visual inspiration
only; application behavior and live-data safety states remain unchanged.

Treatment now has expandable per-detection cards and a labeled demo sample,
with no spray control at the bottom. Unassigned detections are not claimed as
distinct physical areas. The demo never enters Firebase, spray history, or alerts.
History includes a separate confirmed-spray section. Optional Pi
`spray_history.json` must contain a list of records with nonempty `event_id`,
`area_id`, `analysis_id`, ISO `completed_at`, `status: completed`, and
`hardware_confirmed: true`. Pending/unconfirmed or future-dated records are
rejected. The current Pi does not produce this feed; it displays Not configured.
No pump/servo commands or acknowledgement producer are implemented here.

Dashboard includes an owner-authorized Spray button, disabled until verified AI
target coordinates, calibrated actuator transport, and completion acknowledgement
exist. These integrations display Not configured. The Treatment tab has seven
Day 1–7 markers, all pending without a confirmed spray event. The treatment model
uses seven elapsed 24-hour periods; daily assessment and recovery notifications
are not configured. Markers measure time, not recovery or permission to respray.

## Compact dashboard and connection alerts

Dashboard shows only a connection summary, temperature/humidity, and the latest
rice-field image/classification. Full analysis and component status open in
detail sheets. Treatment and History remain separate tabs.

Alerts now reports connection failures, not pest detections. Red means an
explicit disconnect; amber means an expired hardware heartbeat. Unknown and
not-configured hardware are not treated as disconnected. One system alert sound
is requested for each newly detected failure while the app is open; device sound
settings apply. Background push notifications are not implemented.

Hardware telemetry may supply boolean `esp32_online`, `camera_online`,
`huskylens_online`, `sprayer_online`, and `solar_online`, with `readings_at`.
An optional `configured_components` list uses these same field names. Configured
components need a heartbeat within five minutes. If the Pi cannot be reached,
downstream component states become unknown rather than inventing failures.
Firebase status represents a recent successful sync, not continuous cloud
connectivity; old sync status becomes unknown.

## Firestore integration update

The Pi Firebase Admin credential is outside source control. Reports are queued
in `cloud_queue` and synchronized by `smart-scarecrow-firebase.service` every
30 seconds. Each report uses its existing analysis ID as the Firestore document
ID under `scarecrowapi-9d4ad / rice_field_analyses`; creation is followed by
read-back verification. Failure preserves the queue, without re-running Gemini.
Verified reports are archived on the Pi and served as `history.json`. The app
loads saved history and last-sync status every 30 seconds through the Pi.
History contains reports synced since this integration, not all past uploads.
Images remain local; Firebase Storage and paid billing are not enabled by this
integration. Images are retained now, so Pi disk space must be monitored.
AI history survives app restarts via the Pi archive/Firestore records.
Environmental snapshots are still session-only. Sprayer/hardware blockers below
remain unchanged. The older session-only description below applies to v1.2.0.

Four tabs: Dashboard, Alerts, Treatment, History.

## Working sources

The app polls the existing Raspberry Pi `/latest.json` every five seconds.
Each unique validated analysis is added to session history. Existing analysis
data is sampled every 30 minutes while the app runs; snapshots do not invoke
Gemini. Both histories are bounded to 500 entries and reset on app restart.
Offline results are retained but the connection indicator is Offline.
No sample analysis or invented sensor readings appear in the new Dashboard.

Optional `/telemetry.json` may supply numeric `temperature` (Celsius), `humidity`
(percent), `battery_percent`, `solar_watts`, `head_angle`, boolean `esp32_online`,
and ISO-8601 `readings_at`. Missing, future-dated or more than five-minute-old
readings are unavailable. The current Pi service does not create this file;
real hardware must provide these readings. Do not populate it with demo data.

## Not connected yet

- ESP32, environmental sensors, solar telemetry and HuskyLens.
- Camera hardware-health reporting (current image input is test upload).
- Verified monitoring-area IDs (zone-less test uploads remain unassigned).
- Authenticated spray commands, operator confirmation, completion receipts,
  persistent treatment events and treatment UI binding.

Spray is intentionally disabled. A successful network write is not proof that
a sprayer ran. An AI crop classification never automatically starts spraying.
The Treatment model counts elapsed 24-hour periods from a confirmed spray event,
blocks repeated treatment for the same area during a configured observation
period, and becomes Ready for Reassessment after that period. Unit tests cover
this logic; there is no real spray event source wired to the screen yet.
The seven-day period is a configurable monitoring design, not an agronomic
recommendation or guarantee of protection. Actual duration and treatment need
operator/agronomic approval.

## Verification

Run `flutter analyze --no-pub`, `flutter test --no-pub`, and
`flutter build apk --debug --no-pub`. Install the APK as an update. Phone and Pi
must be on a reachable shared LAN; this build is not internet-hosted.
