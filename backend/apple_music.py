"""Apple Music developer token (MusicKit JWT) minting."""

from __future__ import annotations

import os
import time
from pathlib import Path

import jwt
from fastapi import HTTPException

_BACKEND_DIR = Path(__file__).resolve().parent


def mint_developer_token() -> str:
    """Sign an ES256 JWT for MusicKit using the .p8 key from env."""
    team_id = (os.environ.get("APPLE_MUSIC_TEAM_ID") or "").strip()
    key_id = (os.environ.get("APPLE_MUSIC_KEY_ID") or "").strip()
    key_path_raw = (os.environ.get("APPLE_MUSIC_PRIVATE_KEY_PATH") or "").strip()
    if not team_id or not key_id or not key_path_raw:
        raise HTTPException(
            status_code=503,
            detail="Apple Music is not configured on the server",
        )

    key_path = Path(key_path_raw)
    if not key_path.is_absolute():
        key_path = _BACKEND_DIR / key_path
    if not key_path.is_file():
        raise HTTPException(
            status_code=503,
            detail=f"Apple Music private key not found at {key_path}",
        )

    private_key = key_path.read_text(encoding="utf-8")
    now = int(time.time())
    payload = {
        "iss": team_id,
        "iat": now,
        "exp": now + 60 * 60 * 12,
    }
    headers = {"alg": "ES256", "kid": key_id}
    return jwt.encode(payload, private_key, algorithm="ES256", headers=headers)
