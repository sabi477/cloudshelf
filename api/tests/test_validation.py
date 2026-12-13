import os
import sys

import pytest

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from validation import ValidationError, sanitize_filename, validate_new_item  # noqa: E402,I001


def test_sanitize_strips_paths_and_bad_chars():
    assert sanitize_filename("../../etc/passwd") == "passwd"
    assert sanitize_filename("C:\\Users\\me\\my photo (1).png") == "my_photo_1_.png"


def test_sanitize_rejects_empty():
    with pytest.raises(ValidationError):
        sanitize_filename("///")


def test_validate_ok():
    out = validate_new_item(
        {"title": " Lecture notes ", "fileName": "w1.pdf", "contentType": "application/pdf"}
    )
    assert out["title"] == "Lecture notes"
    assert out["fileName"] == "w1.pdf"


@pytest.mark.parametrize(
    "body",
    [
        {"title": "", "fileName": "a.png", "contentType": "image/png"},
        {"title": "x" * 101, "fileName": "a.png", "contentType": "image/png"},
        {"title": "ok", "fileName": "a.exe", "contentType": "application/x-msdownload"},
        "not a dict",
    ],
)
def test_validate_rejects(body):
    with pytest.raises(ValidationError):
        validate_new_item(body)
