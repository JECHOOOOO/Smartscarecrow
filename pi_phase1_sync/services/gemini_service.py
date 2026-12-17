"""Gemini image analysis with strict response validation."""

from __future__ import annotations

import json
from typing import Any

from google import genai
from google.genai import types

from services.image_service import ValidatedImage


CLASSIFICATIONS = {
    "HEALTHY",
    "PEST_INFESTED",
    "HARVESTING",
    "INVALID_IMAGE",
}
REQUIRED_FIELDS = {
    "is_rice_field",
    "classification",
    "confidence",
    "reason",
    "visible_evidence",
}

RICE_FIELD_PROMPT = """You are a strict agricultural image classifier specializing in rice-field monitoring.

Analyze only evidence that is visibly present in the supplied image.

First determine whether the image clearly contains a rice field or recognizable rice plants.

Demonstration / printed-photo rule:
If the image shows a printed photograph or phone/tablet screen clearly displaying a rice field or rice plants (even if a human hand, paper border, or indoor background is partially visible around the edges), treat it as a valid rice-field image (`is_rice_field: true`) and classify the rice crop shown INSIDE the photograph/screen as HEALTHY, PEST_INFESTED, or HARVESTING.

If it does not contain any rice field or rice plants (e.g., an empty indoor room, walls, furniture, different crop, ordinary grass, or unrelated scenery), or is too blurry, dark, distant, or obstructed to analyze, classify it as INVALID_IMAGE.

If it is a valid rice-field image, classify its dominant condition as exactly one of the following:

HEALTHY:
The rice plants are predominantly green or naturally green-yellow, upright, continuous, still rooted, and show no major abnormal damage. There must be no clear evidence of cutting, cleared harvesting rows, stubble, bundled stalks, severe disease, or pest damage.
Young or newly transplanted rice seedlings must also be classified as HEALTHY when they are green, upright, rooted, and arranged in normal planting rows. Visible standing water, wide spacing between young rows, short plant height, and exposed mud are normal early-growth features and are not evidence of pest infestation by themselves.

PEST_INFESTED:
The field contains visible abnormal crop damage such as irregular dead or brown dried patches, bare cracked mud or soil where crops died or failed, stunted/withered brown stalks next to greener rice sections, chewed leaves, holes, lesions, severe uneven discoloration, abnormal wilting, whiteheads, missing plants, visible insects, or patchy collapsed/flattened dead plants. Bare dead patches with cracked soil and withered brown stalks are crop damage (PEST_INFESTED), NEVER HARVESTING. Normal and uniform crop maturity must not be treated as pest infestation.

HARVESTING:
The rice is visibly harvest-ready, currently being harvested, or recently harvested. Evidence MUST show healthy, predominantly uniform golden-yellow mature grain panicles (full and bent heavy grain heads) OR clean, uniform mechanical/manual harvest cuts (neat cut rows, tied bundles, piles of harvested rice, or harvesting equipment) with NO dead/rotted brown patches and NO irregular bare cracked-soil dieback. A person or harvesting machine does not need to appear in the image.

Important differentiation:

- Predominantly green, upright and uncut rice means HEALTHY.
- Young green rice seedlings in a flooded paddy, including sparse or widely spaced planting rows, mean HEALTHY when no specific damage is visible.
- Predominantly uniform golden-yellow mature rice with full and bent grain heads means HARVESTING.
- Clean uniform cut stalks, tied bundles, piles of harvested grain, or harvesting machinery mean HARVESTING.
- Uniform golden maturity means HARVESTING, not PEST_INFESTED.
- Irregular dead/brown dried patches, bare cracked mud/soil where crops died, or patchy brown withered stalks surrounded by greener rice mean PEST_INFESTED, NOT HARVESTING.
- Use PEST_INFESTED only when at least one specific visible damage indicator is present. Do not infer infestation from plant age, short height, row spacing, standing water, exposed soil, image brightness, or normal variation alone.
- Flattened rice alone does not automatically mean HARVESTING.
- Do not invent pests, damage, harvesting activity, people or machinery.
- Base the result only on visible evidence.

Return valid JSON only."""

RESPONSE_SCHEMA = {
    "type": "object",
    "properties": {
        "is_rice_field": {"type": "boolean"},
        "classification": {
            "type": "string",
            "enum": sorted(CLASSIFICATIONS),
        },
        "confidence": {"type": "integer", "minimum": 0, "maximum": 100},
        "reason": {"type": "string"},
        "visible_evidence": {
            "type": "array",
            "items": {"type": "string"},
        },
    },
    "required": sorted(REQUIRED_FIELDS),
    "additionalProperties": False,
}


class GeminiError(RuntimeError):
    """Base class for controlled Gemini failures."""


class GeminiConfigurationError(GeminiError):
    pass


class GeminiRequestError(GeminiError):
    pass


class GeminiResponseError(GeminiError):
    pass


def parse_and_validate_response(raw_response: str) -> dict[str, Any]:
    cleaned = raw_response.strip()
    if cleaned.startswith("```"):
        lines = cleaned.splitlines()
        if lines and lines[0].strip().startswith("```"):
            lines = lines[1:]
        if lines and lines[-1].strip() == "```":
            lines = lines[:-1]
        cleaned = "\n".join(lines).strip()

    try:
        payload = json.loads(cleaned)
    except (json.JSONDecodeError, TypeError) as exc:
        raise GeminiResponseError("Gemini returned malformed JSON.") from exc
    if not isinstance(payload, dict):
        raise GeminiResponseError("Gemini response must be a JSON object.")
    missing = REQUIRED_FIELDS - payload.keys()
    if missing:
        raise GeminiResponseError(
            "Gemini response is missing fields: " + ", ".join(sorted(missing))
        )
    unexpected = payload.keys() - REQUIRED_FIELDS
    if unexpected:
        raise GeminiResponseError(
            "Gemini response contains unexpected fields: "
            + ", ".join(sorted(unexpected))
        )

    classification = payload["classification"]
    if classification not in CLASSIFICATIONS:
        raise GeminiResponseError("Gemini returned an unsupported classification.")
    confidence = payload["confidence"]
    if isinstance(confidence, bool) or not isinstance(confidence, int) or not 0 <= confidence <= 100:
        raise GeminiResponseError("Gemini confidence must be an integer from 0 to 100.")
    if not isinstance(payload["is_rice_field"], bool):
        raise GeminiResponseError("is_rice_field must be a boolean.")
    expected_rice_value = classification != "INVALID_IMAGE"
    if payload["is_rice_field"] is not expected_rice_value:
        raise GeminiResponseError(
            "is_rice_field contradicts the returned classification."
        )
    if not isinstance(payload["reason"], str) or not payload["reason"].strip():
        raise GeminiResponseError("Gemini reason must be a non-empty string.")
    evidence = payload["visible_evidence"]
    if not isinstance(evidence, list) or not all(
        isinstance(item, str) and item.strip() for item in evidence
    ):
        raise GeminiResponseError("visible_evidence must be a list of non-empty strings.")
    return payload


class GeminiService:
    def __init__(
        self,
        api_key: str,
        model: str,
        *,
        timeout_seconds: int = 60,
        client: Any | None = None,
    ) -> None:
        if not api_key:
            raise GeminiConfigurationError("GEMINI_API_KEY is missing.")
        if not model:
            raise GeminiConfigurationError("GEMINI_MODEL is missing.")
        self.model = model
        self.client = client or genai.Client(
            api_key=api_key,
            http_options=types.HttpOptions(timeout=timeout_seconds * 1000),
        )

    def test_text_connection(self) -> None:
        response = self._request(
            contents="Reply with exactly GEMINI_CONNECTION_OK and nothing else."
        )
        if "GEMINI_CONNECTION_OK" not in (response.text or ""):
            raise GeminiRequestError(
                "Gemini responded, but the text connection check was unexpected."
            )

    def analyze(self, image: ValidatedImage) -> dict[str, Any]:
        last_error: GeminiResponseError | None = None
        for _attempt in range(2):
            response = self._request(
                contents=[
                    RICE_FIELD_PROMPT,
                    types.Part.from_bytes(data=image.data, mime_type=image.mime_type),
                ],
                config=types.GenerateContentConfig(
                    response_mime_type="application/json",
                    response_json_schema=RESPONSE_SCHEMA,
                ),
            )
            try:
                return parse_and_validate_response(response.text or "")
            except GeminiResponseError as exc:
                last_error = exc
        raise GeminiResponseError(
            "Gemini returned an invalid response twice; no classification was guessed. "
            f"Last validation error: {last_error}"
        )

    def _request(self, **kwargs: Any) -> Any:
        try:
            return self.client.models.generate_content(model=self.model, **kwargs)
        except GeminiError:
            raise
        except Exception as exc:  # SDK transports expose several exception types.
            message = str(exc).lower()
            status = getattr(exc, "status_code", None) or getattr(exc, "code", None)
            if status == 429 or "quota" in message or "resource exhausted" in message:
                raise GeminiRequestError(
                    "Gemini quota is exhausted or rate-limited. Try again later."
                ) from exc
            if status in (500, 502, 503, 504) or "high demand" in message:
                raise GeminiRequestError(
                    "Gemini is temporarily unavailable or experiencing high demand. "
                    "Try again shortly."
                ) from exc
            if status == 404 or ("model" in message and "not found" in message):
                raise GeminiConfigurationError(
                    f"Configured GEMINI_MODEL '{self.model}' is unavailable to this API key."
                ) from exc
            if "timeout" in message or isinstance(exc, TimeoutError):
                raise GeminiRequestError("Gemini request timed out.") from exc
            if any(term in message for term in ("connect", "network", "dns", "unreachable")):
                raise GeminiRequestError(
                    "Cannot reach Gemini. Check the Raspberry Pi internet connection."
                ) from exc
            if status in (401, 403) or "api key" in message or "permission" in message:
                raise GeminiConfigurationError(
                    "Gemini authentication failed. Check GEMINI_API_KEY and API access."
                ) from exc
            raise GeminiRequestError("Gemini request failed.") from exc
