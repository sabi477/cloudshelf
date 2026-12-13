"""CloudShelf API - Azure Functions (Python v2 programming model).

Runs on Azure, stores data in AWS (DynamoDB + S3). AWS credentials come from
Azure Key Vault through Key Vault references, never from code.
"""
import json
import logging
import os
import time
import uuid
from decimal import Decimal

import azure.functions as func
import boto3
from boto3.dynamodb.conditions import Key
from botocore.config import Config

from auth import AuthError, validate_request
from validation import MAX_FILE_BYTES, ValidationError, validate_new_item

app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)

REGION = os.environ.get("AWS_REGION", "eu-central-1")
BUCKET = os.environ.get("S3_BUCKET", "")
TABLE = os.environ.get("DDB_TABLE", "")
URL_TTL = 600  # presigned URLs live 10 minutes

_s3 = None
_table = None


def s3():
    global _s3
    if _s3 is None:
        _s3 = boto3.client(
            "s3",
            region_name=REGION,
            endpoint_url=f"https://s3.{REGION}.amazonaws.com",
            config=Config(signature_version="s3v4", s3={"addressing_style": "virtual"}),
        )
    return _s3


def table():
    global _table
    if _table is None:
        _table = boto3.resource("dynamodb", region_name=REGION).Table(TABLE)
    return _table


def _default(o):
    if isinstance(o, Decimal):
        return int(o) if o == o.to_integral_value() else float(o)
    raise TypeError


def respond(body, status=200):
    return func.HttpResponse(
        json.dumps(body, default=_default), status_code=status, mimetype="application/json"
    )


def authed(handler):
    """Decorator: validate the Entra token and pass claims to the handler."""
    def wrapper(req: func.HttpRequest) -> func.HttpResponse:
        try:
            claims = validate_request(req)
        except AuthError as exc:
            return respond({"error": str(exc)}, 401)
        if not (TABLE and BUCKET):
            return respond({"error": "storage backend (AWS) is not configured yet"}, 503)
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
    if item.get("status") == "processed" and item.get("s3Key"):
        item["viewUrl"] = s3().generate_presigned_url(
            "get_object", Params={"Bucket": BUCKET, "Key": item["s3Key"]}, ExpiresIn=URL_TTL
        )
    return item


@app.route(route="health", methods=["GET"])
def health(req: func.HttpRequest) -> func.HttpResponse:
    return respond({"status": "ok", "time": int(time.time())})


@app.route(route="items", methods=["GET", "POST"])
@authed
def items(req: func.HttpRequest, claims: dict) -> func.HttpResponse:
    user_id = claims["oid"]

    if req.method == "GET":
        result = table().query(KeyConditionExpression=Key("userId").eq(user_id))
        data = sorted(result.get("Items", []), key=lambda i: i.get("createdAt", 0), reverse=True)
        return respond({"items": [with_view_url(i) for i in data]})

    # POST: create metadata + presigned upload form
    try:
        body = req.get_json()
    except ValueError:
        raise ValidationError("invalid JSON") from None
    data = validate_new_item(body)
    item_id = uuid.uuid4().hex
    s3_key = f"uploads/{user_id}/{item_id}/{data['fileName']}"
    item = {
        "userId": user_id,
        "itemId": item_id,
        "owner": claims.get("name") or claims.get("preferred_username", ""),
        "title": data["title"],
        "description": data["description"],
        "fileName": data["fileName"],
        "contentType": data["contentType"],
        "s3Key": s3_key,
        "status": "pending",
        "createdAt": int(time.time()),
    }
    table().put_item(Item=item)
    upload = s3().generate_presigned_post(
        Bucket=BUCKET,
        Key=s3_key,
        Fields={"Content-Type": data["contentType"]},
        Conditions=[
            {"Content-Type": data["contentType"]},
            ["content-length-range", 1, MAX_FILE_BYTES],
        ],
        ExpiresIn=URL_TTL,
    )
    return respond({"item": item, "upload": upload}, 201)


@app.route(route="items/{item_id}", methods=["GET", "DELETE"])
@authed
def item_detail(req: func.HttpRequest, claims: dict) -> func.HttpResponse:
    user_id = claims["oid"]
    item_id = req.route_params.get("item_id", "")
    found = table().get_item(Key={"userId": user_id, "itemId": item_id}).get("Item")
    if not found:
        return respond({"error": "not found"}, 404)

    if req.method == "GET":
        return respond({"item": with_view_url(found)})

    keys = [found["s3Key"], f"processed/{user_id}/{item_id}.json"]
    s3().delete_objects(Bucket=BUCKET, Delete={"Objects": [{"Key": k} for k in keys]})
    table().delete_item(Key={"userId": user_id, "itemId": item_id})
    return respond({"deleted": item_id})
