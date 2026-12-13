"""CloudShelf file processor - AWS Lambda, triggered by S3 ObjectCreated events.

For every uploaded file under uploads/<userId>/<itemId>/<fileName> it:
  1. reads the object and computes size + SHA-256,
  2. writes a JSON "receipt" to processed/<userId>/<itemId>.json (a file produced by the app),
  3. marks the DynamoDB item as processed.
"""
import datetime
import hashlib
import json
import logging
import os
import urllib.parse

import boto3
from botocore.exceptions import ClientError

log = logging.getLogger()
log.setLevel(logging.INFO)

s3 = boto3.client("s3")
table = boto3.resource("dynamodb").Table(os.environ["TABLE_NAME"])


def handler(event, context):
    processed = 0
    for record in event.get("Records", []):
        bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])
        parts = key.split("/")
        if len(parts) < 4 or parts[0] != "uploads":
            log.info("skipping %s", key)
            continue
        user_id, item_id = parts[1], parts[2]

        obj = s3.get_object(Bucket=bucket, Key=key)
        digest = hashlib.sha256()
        size = 0
        for chunk in obj["Body"].iter_chunks(1024 * 1024):
            digest.update(chunk)
            size += len(chunk)

        now = datetime.datetime.now(datetime.timezone.utc).isoformat()
        receipt_key = f"processed/{user_id}/{item_id}.json"
        receipt = {
            "itemId": item_id,
            "sourceKey": key,
            "contentType": obj.get("ContentType"),
            "sizeBytes": size,
            "sha256": digest.hexdigest(),
            "processedAt": now,
            "processor": context.function_name if context else "local",
        }
        s3.put_object(
            Bucket=bucket,
            Key=receipt_key,
            Body=json.dumps(receipt, indent=2).encode(),
            ContentType="application/json",
        )

        try:
            table.update_item(
                Key={"userId": user_id, "itemId": item_id},
                UpdateExpression="SET #s = :s, sizeBytes = :z, sha256 = :h, processedAt = :t, receiptKey = :r",
                ConditionExpression="attribute_exists(itemId)",
                ExpressionAttributeNames={"#s": "status"},
                ExpressionAttributeValues={
                    ":s": "processed",
                    ":z": size,
                    ":h": receipt["sha256"],
                    ":t": now,
                    ":r": receipt_key,
                },
            )
        except ClientError as exc:
            if exc.response["Error"]["Code"] == "ConditionalCheckFailedException":
                log.warning("item %s no longer exists, receipt kept", item_id)
            else:
                raise
        processed += 1
        log.info("processed %s (%d bytes)", key, size)
    return {"processed": processed}
