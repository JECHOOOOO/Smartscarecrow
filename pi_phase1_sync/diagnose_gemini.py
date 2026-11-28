"""Print a credential-safe Gemini connectivity diagnostic."""

from __future__ import annotations

from google import genai
from google.genai import types

from config import Settings


def main() -> None:
    settings = Settings.from_env(require_gemini=True)
    client = genai.Client(
        api_key=settings.gemini_api_key,
        http_options=types.HttpOptions(timeout=30_000),
    )
    print(f"Model: {settings.gemini_model}")
    try:
        response = client.models.generate_content(
            model=settings.gemini_model,
            contents="Reply with exactly GEMINI_CONNECTION_OK.",
        )
    except Exception as exc:
        print(f"Exception type: {type(exc).__name__}")
        print(f"Status code: {getattr(exc, 'status_code', None)}")
        print(f"Code: {getattr(exc, 'code', None)}")
        print(f"Message: {exc}")
        raise SystemExit(1)
    print(f"Response: {(response.text or '').strip()}")


if __name__ == "__main__":
    main()
