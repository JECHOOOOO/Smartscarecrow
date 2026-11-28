# Smart Scarecrow — Phase 1

This Raspberry Pi command-line program validates one test image, sends it to
Gemini for strict rice-field classification, stores the validated image locally
on the Raspberry Pi, writes the analysis metadata to Cloud Firestore, and prints
a safe terminal summary. It does not contain dashboard, camera, servo,
deterrence, telemetry, or Cloud Storage code.

## Environment

Verified target: Debian 12 Bookworm, ARM64 (`aarch64`), Python 3.11.2.

```bash
cd /home/rpi/smart-scarecrow-phase1
source .venv/bin/activate
```

## Secure Gemini configuration

1. Open Google AI Studio and create/manage a Gemini API key.
2. Check which stable image-understanding model is available to that key.
3. Edit `.env` locally on the Pi. Do not paste credentials into source files:

```dotenv
GEMINI_API_KEY=your-key
GEMINI_MODEL=the-stable-image-model-available-to-your-key
```

Test text connectivity before supplying an image:

```bash
python main.py --test-gemini
```

## Image dry-run

Place the supplied photograph in `test_images/`, then run:

```bash
python main.py --image test_images/ricefield.jpg --zone A --angle 45 --no-firebase
```

Valid zone bearings are A: 0–90, B: 91–180, C: 181–270, D: 271–359.

## Firestore Spark configuration (only after Gemini dry-run succeeds)

1. Open Firebase Console and create or select a Firebase project.
2. In **Build → Firestore Database**, create a Cloud Firestore database and
   choose the region appropriate for the deployment.
3. Keep the project on the no-cost Spark plan. Do not enable Cloud Storage or
   attach a billing account for this Phase 1 configuration.
4. In **Project settings → Service accounts**, select **Generate new private key**.
5. Download the JSON directly to your trusted computer. Never commit or share it.
6. On the Pi, create a protected credential directory and place the JSON there:

```bash
mkdir -p /home/rpi/secure
chmod 700 /home/rpi/secure
chmod 600 /home/rpi/secure/firebase-service-account.json
```

7. Set these values in `.env`:

```dotenv
FIREBASE_SERVICE_ACCOUNT_PATH=/home/rpi/secure/firebase-service-account.json
FIREBASE_PROJECT_ID=your-project-id
```

Run the real Firestore save only after the dry-run result has been reviewed:

```bash
python main.py --image test_images/ricefield.jpg --zone A --angle 45
```

Images are stored locally with restrictive permissions under unique
`stored_images/YYYY/MM/DD/<uuid>.<ext>` paths. Firestore documents are stored in
`rice_field_analyses/<analysis_id>` and contain the relative local path plus a
SHA-256 integrity hash. No image bytes or Storage URL are written to Firestore.
If Gemini succeeds but Firestore fails, the validated result is preserved under
the ignored `retry_queue/` directory for later synchronization.

## Tests

All external Gemini and Firebase behavior is mocked during automated tests:

```bash
pytest -q
```

## Credential hygiene

`.env`, service-account JSON files, locally stored field images, retry payloads,
virtual environments, caches, temporary images, and sensitive logs are excluded
by `.gitignore`.
The program never logs or prints API keys, private keys, or authentication tokens.
