import hashlib
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), ".."))
from processing import UPLOADS_PREFIX, digest, parse_subject  # noqa: E402,I001


def test_parse_subject():
    assert parse_subject(UPLOADS_PREFIX + "u1/i1/a.pdf") == ("u1", "i1", "u1/i1/a.pdf")


def test_parse_subject_ignores_other_blobs():
    assert parse_subject("/blobServices/default/containers/processed/blobs/u1/i1.json") is None
    assert parse_subject(UPLOADS_PREFIX + "loose-file") is None


def test_digest():
    assert digest([b"ab", b"c"]) == (3, hashlib.sha256(b"abc").hexdigest())
