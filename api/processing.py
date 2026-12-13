"""Pure helpers for the upload processor (no cloud imports, so they are unit-testable)."""
import hashlib

UPLOADS_PREFIX = "/blobServices/default/containers/uploads/blobs/"


def parse_subject(subject: str):
    """Return (userId, itemId, blobName) for an Event Grid BlobCreated subject under uploads/, else None."""
    if not subject.startswith(UPLOADS_PREFIX):
        return None
    name = subject[len(UPLOADS_PREFIX):]
    parts = name.split("/")
    if len(parts) != 3 or not all(parts):
        return None
    return parts[0], parts[1], name


def digest(chunks):
    """Return (size, sha256 hex) of an iterable of byte chunks."""
    sha, size = hashlib.sha256(), 0
    for chunk in chunks:
        sha.update(chunk)
        size += len(chunk)
    return size, sha.hexdigest()
