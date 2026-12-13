"""Clients for Blob Storage (Azure, managed identity) and Firestore (Google Cloud, Key Vault credential)."""
import datetime
import json
import os
from functools import lru_cache

from azure.identity import ManagedIdentityCredential
from azure.storage.blob import BlobSasPermissions, BlobServiceClient, generate_blob_sas
from google.cloud import firestore
from google.oauth2 import service_account

ACCOUNT = os.environ.get("FILES_ACCOUNT", "")
URL_TTL = datetime.timedelta(minutes=10)


def configured() -> bool:
    return bool(ACCOUNT) and os.environ.get("GOOGLE_CREDENTIALS_JSON", "").lstrip().startswith("{")


@lru_cache(maxsize=1)
def _blobs() -> BlobServiceClient:
    credential = ManagedIdentityCredential(client_id=os.environ.get("AZURE_CLIENT_ID"))
    return BlobServiceClient(f"https://{ACCOUNT}.blob.core.windows.net", credential=credential)


@lru_cache(maxsize=1)
def _db() -> firestore.Client:
    info = json.loads(os.environ["GOOGLE_CREDENTIALS_JSON"])
    credentials = service_account.Credentials.from_service_account_info(info)
    return firestore.Client(project=info["project_id"], credentials=credentials)


def user_items(user_id: str):
    return _db().collection("users").document(user_id).collection("items")


def blob(container: str, name: str):
    return _blobs().get_blob_client(container, name)


def sas_url(container: str, name: str, *, read=False, write=False, content_type=None) -> str:
    """URL for one blob, signed with a user delegation key (no storage account key)."""
    now = datetime.datetime.now(datetime.timezone.utc)
    start, expiry = now - datetime.timedelta(minutes=5), now + URL_TTL
    token = generate_blob_sas(
        account_name=ACCOUNT,
        container_name=container,
        blob_name=name,
        user_delegation_key=_blobs().get_user_delegation_key(start, expiry),
        permission=BlobSasPermissions(read=read, create=write, write=write),
        start=start,
        expiry=expiry,
        protocol="https",
        content_type=content_type,
    )
    return f"{blob(container, name).url}?{token}"
