"""Apple/Google Sign In verification, app-issued JWT, and FastAPI auth dependency."""

from __future__ import annotations

import logging
import os
import time
import uuid
from typing import Optional

import jwt
from fastapi import Depends, Header, HTTPException, status
from jwt import PyJWKClient
from sqlalchemy.orm import Session

from database import get_db
from models import User

logger = logging.getLogger(__name__)

JWT_SECRET = os.environ.get("JWT_SECRET", "dev-secret-change-me")
JWT_ALG = "HS256"
JWT_TTL_SECONDS = 60 * 60 * 24 * 30  # 30 days

APPLE_ISSUER = "https://appleid.apple.com"
APPLE_JWKS_URL = "https://appleid.apple.com/auth/keys"
# Comma-separated bundle IDs / Services IDs, e.g.
# APPLE_AUDIENCE=com.jacobhancock.HypeMusic,com.jacobhancock.HypeMusic.signin
APPLE_AUDIENCES = [
    a.strip()
    for a in os.environ.get("APPLE_AUDIENCE", "com.jacobhancock.HypeMusic").split(",")
    if a.strip()
]

GOOGLE_ISSUERS = ("https://accounts.google.com", "accounts.google.com")
GOOGLE_JWKS_URL = "https://www.googleapis.com/oauth2/v3/certs"
# iOS OAuth client ID from Google Cloud Console (comma-separated if multiple).
GOOGLE_CLIENT_IDS = [
    c.strip()
    for c in os.environ.get("GOOGLE_CLIENT_ID", "").split(",")
    if c.strip()
]


_jwk_client: Optional[PyJWKClient] = None
_google_jwk_client: Optional[PyJWKClient] = None


def _get_jwk_client() -> PyJWKClient:
    global _jwk_client
    if _jwk_client is None:
        # PyJWKClient caches keys in-memory by default.
        _jwk_client = PyJWKClient(APPLE_JWKS_URL)
    return _jwk_client


def _get_google_jwk_client() -> PyJWKClient:
    global _google_jwk_client
    if _google_jwk_client is None:
        _google_jwk_client = PyJWKClient(GOOGLE_JWKS_URL)
    return _google_jwk_client


def _token_audience_hint(identity_token: str) -> str:
    """Best-effort read of `aud` for clearer configuration errors."""
    try:
        unverified = jwt.decode(
            identity_token,
            options={"verify_signature": False},
            algorithms=["RS256"],
        )
        return str(unverified.get("aud"))
    except Exception:
        return "(unreadable)"


def verify_apple_identity_token(identity_token: str) -> dict:
    """Verify Apple's identity token signature, issuer, audience, expiry.

    Returns the decoded payload (contains `sub`, optionally `email`).
    """
    try:
        signing_key = _get_jwk_client().get_signing_key_from_jwt(identity_token).key
        payload = jwt.decode(
            identity_token,
            signing_key,
            algorithms=["RS256"],
            audience=APPLE_AUDIENCES,
            issuer=APPLE_ISSUER,
            leeway=60,
        )
        return payload
    except jwt.PyJWTError as e:
        token_aud = _token_audience_hint(identity_token)
        logger.warning(
            "Apple identity token rejected: %s (token aud=%s, expected one of %s)",
            e,
            token_aud,
            APPLE_AUDIENCES,
        )
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=(
                f"Invalid Apple identity token: {e}. "
                f"Token aud={token_aud!r}; set APPLE_AUDIENCE in backend/.env to match."
            ),
        )


def verify_google_identity_token(identity_token: str) -> dict:
    """Verify Google's ID token (signature, issuer, audience, expiry).

    Returns the decoded payload (contains `sub`, optionally `email`, `picture`).
    """
    if not GOOGLE_CLIENT_IDS:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="Google sign-in is not configured (set GOOGLE_CLIENT_ID in backend/.env).",
        )
    try:
        signing_key = _get_google_jwk_client().get_signing_key_from_jwt(identity_token).key
        payload = jwt.decode(
            identity_token,
            signing_key,
            algorithms=["RS256"],
            audience=GOOGLE_CLIENT_IDS,
            issuer=GOOGLE_ISSUERS,
            leeway=60,
        )
        return payload
    except jwt.PyJWTError as e:
        token_aud = _token_audience_hint(identity_token)
        logger.warning(
            "Google identity token rejected: %s (token aud=%s, expected one of %s)",
            e,
            token_aud,
            GOOGLE_CLIENT_IDS,
        )
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=(
                f"Invalid Google identity token: {e}. "
                f"Token aud={token_aud!r}; set GOOGLE_CLIENT_ID in backend/.env to match "
                "the iOS OAuth client ID."
            ),
        )


def create_app_jwt(user_id: str) -> str:
    now = int(time.time())
    payload = {"sub": user_id, "iat": now, "exp": now + JWT_TTL_SECONDS}
    return jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALG)


def decode_app_jwt(token: str) -> dict:
    try:
        return jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALG])
    except jwt.PyJWTError as e:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail=f"Invalid token: {e}",
        )


def get_current_user(
    authorization: Optional[str] = Header(default=None),
    db: Session = Depends(get_db),
) -> User:
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Missing bearer token",
        )
    token = authorization.split(" ", 1)[1].strip()
    payload = decode_app_jwt(token)
    raw_sub = payload.get("sub")
    if not raw_sub:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Token missing subject",
        )
    try:
        user_id = uuid.UUID(raw_sub)
    except ValueError:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Invalid subject",
        )
    user = db.get(User, user_id)
    if not user:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="User not found",
        )
    return user


def get_optional_current_user(
    authorization: Optional[str] = Header(default=None),
    db: Session = Depends(get_db),
) -> Optional[User]:
    """Return the signed-in user when a valid bearer token is present."""
    if not authorization or not authorization.lower().startswith("bearer "):
        return None
    token = authorization.split(" ", 1)[1].strip()
    try:
        payload = decode_app_jwt(token)
    except HTTPException:
        return None
    raw_sub = payload.get("sub")
    if not raw_sub:
        return None
    try:
        user_id = uuid.UUID(raw_sub)
    except ValueError:
        return None
    return db.get(User, user_id)
