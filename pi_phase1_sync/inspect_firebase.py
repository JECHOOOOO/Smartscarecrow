"""Inspect project metadata and Firestore access without printing secrets."""
import json
from config import Settings
from services.firebase_service import FirebaseService

settings = Settings.from_env(require_gemini=False, require_firebase=True)
metadata = json.loads(settings.firebase_service_account_path.read_text())
print('Configured project:', settings.firebase_project_id)
print('Credential project:', metadata.get('project_id'))
if metadata.get('project_id') != settings.firebase_project_id:
    raise SystemExit('STOP: configured project and credential project differ.')
service = FirebaseService.from_settings(settings)
try:
    list(service.database.collection('rice_field_analyses').limit(1).stream(timeout=15, retry=None))
except Exception as exc:
    print('Firestore access failed:', type(exc).__name__)
    print('Details:', getattr(exc, 'message', 'No additional detail'))
    raise SystemExit(1)
print('Firestore read access: OK')
