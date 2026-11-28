import json

import pytest

from services.gemini_service import (
    GeminiRequestError,
    GeminiResponseError,
    GeminiService,
    parse_and_validate_response,
)
from services.image_service import ValidatedImage


VALID = {
    "is_rice_field": True,
    "classification": "HEALTHY",
    "confidence": 92,
    "reason": "Predominantly green and upright rice plants are visible.",
    "visible_evidence": ["Green foliage", "Upright uncut plants"],
}


def test_valid_json_with_code_fence():
    raw = "```json\n" + json.dumps(VALID) + "\n```"
    assert parse_and_validate_response(raw) == VALID


def test_invalid_classification_rejected():
    value = {**VALID, "classification": "UNKNOWN"}
    with pytest.raises(GeminiResponseError):
        parse_and_validate_response(json.dumps(value))


@pytest.mark.parametrize("confidence", [-1, 101, 50.5, True])
def test_invalid_confidence_rejected(confidence):
    value = {**VALID, "confidence": confidence}
    with pytest.raises(GeminiResponseError):
        parse_and_validate_response(json.dumps(value))


def test_contradictory_rice_flag_rejected():
    value = {**VALID, "is_rice_field": False}
    with pytest.raises(GeminiResponseError):
        parse_and_validate_response(json.dumps(value))


class FakeResponse:
    def __init__(self, text):
        self.text = text


class FakeModels:
    def __init__(self, outcomes):
        self.outcomes = list(outcomes)
        self.calls = 0

    def generate_content(self, **_kwargs):
        outcome = self.outcomes[self.calls]
        self.calls += 1
        if isinstance(outcome, Exception):
            raise outcome
        return FakeResponse(outcome)


class FakeClient:
    def __init__(self, outcomes):
        self.models = FakeModels(outcomes)


def sample_image(tmp_path):
    return ValidatedImage(tmp_path / "rice.jpg", b"image", "image/jpeg", ".jpg", 10, 10, False)


def test_malformed_response_retried_once(tmp_path):
    client = FakeClient(["not-json", "still-not-json"])
    service = GeminiService("test-key", "test-model", client=client)
    with pytest.raises(GeminiResponseError):
        service.analyze(sample_image(tmp_path))
    assert client.models.calls == 2


def test_valid_second_response_after_retry(tmp_path):
    client = FakeClient(["not-json", json.dumps(VALID)])
    service = GeminiService("test-key", "test-model", client=client)
    assert service.analyze(sample_image(tmp_path)) == VALID
    assert client.models.calls == 2


def test_timeout_is_controlled(tmp_path):
    service = GeminiService(
        "test-key", "test-model", client=FakeClient([TimeoutError("timeout")])
    )
    with pytest.raises(GeminiRequestError, match="timed out"):
        service.analyze(sample_image(tmp_path))


class HighDemandError(Exception):
    status_code = 503


def test_high_demand_is_controlled(tmp_path):
    service = GeminiService(
        "test-key", "test-model", client=FakeClient([HighDemandError("high demand")])
    )
    with pytest.raises(GeminiRequestError, match="temporarily unavailable"):
        service.analyze(sample_image(tmp_path))
