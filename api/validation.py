"""Pure input-validation helpers (no cloud imports, so they are unit-testable)."""
import re

MAX_TITLE = 100
MAX_DESCRIPTION = 500
MAX_FILE_BYTES = 10 * 1024 * 1024  # 10 MB, checked in the browser and by the processor
ALLOWED_CONTENT_TYPES = {
    "image/jpeg",
    "image/png",
    "image/gif",
    "image/webp",
    "application/pdf",
    "text/plain",
}

_SAFE = re.compile(r"[^A-Za-z0-9._-]+")


class ValidationError(ValueError):
    pass


def sanitize_filename(name: str) -> str:
    """Keep only a safe base name so it can be used inside a blob name."""
    name = (name or "").replace("\\", "/").split("/")[-1].strip()
    name = _SAFE.sub("_", name).strip("._")
    if not name:
        raise ValidationError("fileName is required")
    return name[:120]


def validate_new_item(body: dict) -> dict:
    if not isinstance(body, dict):
        raise ValidationError("JSON object expected")
    title = str(body.get("title", "")).strip()
    description = str(body.get("description", "")).strip()
    content_type = str(body.get("contentType", "")).strip().lower()
    if not title:
        raise ValidationError("title is required")
    if len(title) > MAX_TITLE:
        raise ValidationError(f"title must be at most {MAX_TITLE} characters")
    if len(description) > MAX_DESCRIPTION:
        raise ValidationError(f"description must be at most {MAX_DESCRIPTION} characters")
    if content_type not in ALLOWED_CONTENT_TYPES:
        raise ValidationError("unsupported file type")
    return {
        "title": title,
        "description": description,
        "fileName": sanitize_filename(str(body.get("fileName", ""))),
        "contentType": content_type,
    }
