"""Validates Microsoft Entra ID access tokens (v2) sent by the SPA."""
import os

import jwt
from jwt import PyJWKClient

TENANT_ID = os.environ.get("ENTRA_TENANT_ID", "")
CLIENT_ID = os.environ.get("ENTRA_CLIENT_ID", "")
REQUIRED_SCOPE = "access_as_user"

_jwks_client = None


class AuthError(Exception):
    pass


def _jwks() -> PyJWKClient:
    global _jwks_client
    if _jwks_client is None:
        _jwks_client = PyJWKClient(
            f"https://login.microsoftonline.com/{TENANT_ID}/discovery/v2.0/keys",
            cache_keys=True,
        )
    return _jwks_client


def validate_request(req) -> dict:
    """Return the token claims, or raise AuthError."""
    if not TENANT_ID or not CLIENT_ID:
        raise AuthError("API is not configured for Entra ID yet")
    header = req.headers.get("Authorization", "")
    if not header.startswith("Bearer "):
        raise AuthError("missing bearer token")
    token = header[len("Bearer "):]
    try:
        key = _jwks().get_signing_key_from_jwt(token).key
        claims = jwt.decode(
            token,
            key,
            algorithms=["RS256"],
            audience=[CLIENT_ID, f"api://{CLIENT_ID}"],
            issuer=f"https://login.microsoftonline.com/{TENANT_ID}/v2.0",
            options={"require": ["exp", "iat", "aud", "iss"]},
        )
    except jwt.PyJWTError as exc:
        raise AuthError(f"invalid token: {exc}") from exc

    scopes = claims.get("scp", "").split()
    if REQUIRED_SCOPE not in scopes:
        raise AuthError("required scope missing")
    if not claims.get("oid"):
        raise AuthError("token has no oid claim")
    return claims
