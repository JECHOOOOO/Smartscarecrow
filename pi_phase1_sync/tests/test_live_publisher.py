import io
import json

from PIL import Image

from services.image_service import ValidatedImage
from services.live_publisher import publish_live_result


def test_publish_live_result_writes_json_and_compressed_image(tmp_path):
    image_buffer = io.BytesIO()
    Image.new("RGB", (1600, 900), "gold").save(image_buffer, format="PNG")
    source = tmp_path / "field.png"
    source.write_bytes(image_buffer.getvalue())
    validated = ValidatedImage(
        source_path=source,
        data=image_buffer.getvalue(),
        mime_type="image/png",
        suffix=".png",
        width=1600,
        height=900,
        was_resized=False,
    )
    analysis = {
        "is_rice_field": True,
        "classification": "HARVESTING",
        "confidence": 94,
        "reason": "Golden mature rice is visible.",
        "visible_evidence": ["Golden grain heads"],
    }

    payload = publish_live_result(
        tmp_path / "live",
        image=validated,
        analysis=analysis,
        zone="UNASSIGNED",
        camera_angle=-1,
        device_id="test-pi",
    )

    saved = json.loads((tmp_path / "live" / "latest.json").read_text())
    preview = tmp_path / "live" / saved["image_path"]
    assert payload["classification"] == "HARVESTING"
    assert saved["analysis_id"] == payload["analysis_id"]
    assert preview.is_file()
    assert preview.stat().st_size < len(validated.data)
    with Image.open(preview) as decoded:
        assert decoded.format == "JPEG"
        assert max(decoded.size) <= 1280
