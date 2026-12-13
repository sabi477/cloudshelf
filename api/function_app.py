"""CloudShelf API and file processor - Azure Functions (Python v2 programming model).

Runs on Azure, keeps files in private Blob Storage and metadata in Google Cloud Firestore.
Blob Storage is accessed with the managed identity; the Google credential comes from
Azure Key Vault through a Key Vault reference, never from code.
"""
import datetime
import json
import logging
import time
import uuid

import azure.functions as func
from azure.core.exceptions import ResourceNotFoundError

import backend
from auth import AuthError, validate_request
from processing import digest, parse_subject
from validation import MAX_FILE_BYTES, ValidationError, validate_new_item

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)


def respond(body, status=200):
    return func.HttpResponse(json.dumps(body), status_code=status, mimetype="application/json")


def authed(handler):
    """Decorator: validate the Entra token and pass claims to the handler."""
    def wrapper(req: func.HttpRequest) -> func.HttpResponse:
        try:
            claims = validate_request(req)
        except AuthError as exc:
            return respond({"error": str(exc)}, 401)
        if not backend.configured():
            return respond({"error": "database (Google Cloud) is not configured yet"}, 503)
        try:
            return handler(req, claims)
        except ValidationError as exc:
            return respond({"error": str(exc)}, 400)
        except Exception:
            logging.exception("unhandled error")
            return respond({"error": "internal error"}, 500)
    wrapper.__name__ = handler.__name__
    return wrapper


def with_view_url(item):
    if item.get("status") == "processed" and item.get("blobName"):
        item["viewUrl"] = backend.sas_url("uploads", item["blobName"], read=True, content_type=item["contentType"])
    return item


@app.route(route="health", methods=["GET"])
def health(req: func.HttpRequest) -> func.HttpResponse:
    return respond({"status": "ok", "time": int(time.time())})


@app.route(route="items", methods=["GET", "POST"])
@authed
def items(req: func.HttpRequest, claims: dict) -> func.HttpResponse:
    user_id = claims["oid"]

    if req.method == "GET":
        data = [doc.to_dict() for doc in backend.user_items(user_id).stream()]
        data.sort(key=lambda i: i.get("createdAt", 0), reverse=True)
        return respond({"items": [with_view_url(i) for i in data]})

    # POST: create metadata + a short-lived upload URL
    try:
        body = req.get_json()
    except ValueError:
        raise ValidationError("invalid JSON") from None
    data = validate_new_item(body)
    item_id = uuid.uuid4().hex
    blob_name = f"{user_id}/{item_id}/{data['fileName']}"
    item = {
        "itemId": item_id,
        "owner": claims.get("name") or claims.get("preferred_username", ""),
        "title": data["title"],
        "description": data["description"],
        "fileName": data["fileName"],
        "contentType": data["contentType"],
        "blobName": blob_name,
        "status": "pending",
        "createdAt": int(time.time()),
    }
    backend.user_items(user_id).document(item_id).set(item)
    upload = {
        "url": backend.sas_url("uploads", blob_name, write=True),
        "headers": {"x-ms-blob-type": "BlockBlob", "Content-Type": data["contentType"]},
    }
    return respond({"item": item, "upload": upload}, 201)


@app.route(route="items/{item_id}", methods=["GET", "DELETE"])
@authed
def item_detail(req: func.HttpRequest, claims: dict) -> func.HttpResponse:
    user_id = claims["oid"]
    item_id = req.route_params.get("item_id", "")
    ref = backend.user_items(user_id).document(item_id)
    found = ref.get().to_dict()
    if not found:
        return respond({"error": "not found"}, 404)

    if req.method == "GET":
        return respond({"item": with_view_url(found)})

    for container, name in (("uploads", found["blobName"]), ("processed", f"{user_id}/{item_id}.json")):
        try:
            backend.blob(container, name).delete_blob()
        except ResourceNotFoundError:
            pass
    ref.delete()
    return respond({"deleted": item_id})


@app.queue_trigger(arg_name="msg", queue_name="uploads", connection="FILES")
def process_upload(msg: func.QueueMessage) -> None:
    """Triggered by the BlobCreated event (not by HTTP): checksum, JSON receipt, mark as processed."""
    parsed = parse_subject(msg.get_json().get("subject", ""))
    if not parsed:
        logging.info("skipping unrelated event")
        return
    user_id, item_id, blob_name = parsed
    source = backend.blob("uploads", blob_name)
    ref = backend.user_items(user_id).document(item_id)

    try:
        props = source.get_blob_properties()
        if props.size > MAX_FILE_BYTES:
            source.delete_blob()
            if ref.get().exists:
                ref.update({"status": "rejected"})
            logging.warning("rejected %s: %d bytes", blob_name, props.size)
            return
        size, sha256 = digest(source.download_blob().chunks())
    except ResourceNotFoundError:
        logging.warning("%s no longer exists", blob_name)
        return

    now = datetime.datetime.now(datetime.timezone.utc).isoformat()
    receipt_name = f"{user_id}/{item_id}.json"
    receipt = {
        "itemId": item_id,
        "source": blob_name,
        "contentType": props.content_settings.content_type,
        "sizeBytes": size,
        "sha256": sha256,
        "processedAt": now,
    }
    backend.blob("processed", receipt_name).upload_blob(json.dumps(receipt, indent=2), overwrite=True)

    if ref.get().exists:
        ref.update({"status": "processed", "sizeBytes": size, "sha256": sha256, "processedAt": now})
    logging.info("processed %s (%d bytes)", blob_name, size)
