"""Spotify Web API calls on behalf of a linked user (refresh token → access token)."""

from __future__ import annotations

import os
from datetime import datetime, timezone
from typing import Any, Optional, Tuple

import httpx
from fastapi import HTTPException

SPOTIFY_TOKEN_URL = "https://accounts.spotify.com/api/token"
SPOTIFY_CURRENTLY_PLAYING = "https://api.spotify.com/v1/me/player/currently-playing"
SPOTIFY_RECENTLY_PLAYED = "https://api.spotify.com/v1/me/player/recently-played"


def refresh_user_access_token(refresh_token: str) -> Tuple[str, Optional[str]]:
    """Swap refresh token for access token.

    Returns ``(access_token, new_refresh_token_or_none)``. Spotify may rotate
    refresh tokens; when ``new_refresh_token_or_none`` is set, callers must
    persist it and stop using the previous refresh token.

    Tokens from our PKCE link flow must be refreshed **without** HTTP Basic auth —
    only ``grant_type``, ``refresh_token``, and ``client_id`` in the form body
    (see Spotify's PKCE refresh example). Sending ``client_secret`` via Basic has
    been observed to break refresh for PKCE-issued tokens.

    If a ``SPOTIFY_CLIENT_SECRET`` is configured, we retry with Basic auth so
    older confidential-client refresh tokens still work.
    """
    client_id = (os.environ.get("SPOTIFY_CLIENT_ID") or "").strip()
    client_secret = (os.environ.get("SPOTIFY_CLIENT_SECRET") or "").strip()
    if not client_id:
        raise HTTPException(status_code=503, detail="Spotify is not configured on the server")

    refresh_token = refresh_token.strip()
    if not refresh_token:
        raise HTTPException(status_code=502, detail="Spotify refresh token is empty")

    form = {
        "grant_type": "refresh_token",
        "refresh_token": refresh_token,
        "client_id": client_id,
    }

    with httpx.Client(timeout=15.0) as client:
        resp = client.post(SPOTIFY_TOKEN_URL, data=form)
        if resp.status_code != 200 and client_secret:
            resp = client.post(
                SPOTIFY_TOKEN_URL,
                data=form,
                auth=(client_id, client_secret),
            )
    if resp.status_code != 200:
        raise HTTPException(
            status_code=502,
            detail=f"Spotify token refresh failed: {resp.text}",
        )
    data = resp.json()
    access = data.get("access_token")
    if not access:
        raise HTTPException(status_code=502, detail="Spotify refresh returned no access_token")
    rotated = data.get("refresh_token")
    new_refresh: Optional[str] = None
    if rotated is not None:
        s = str(rotated).strip()
        if s:
            new_refresh = s
    return str(access), new_refresh


def fetch_currently_playing(access_token: str) -> tuple[Optional[dict[str, Any]], int]:
    """Call Spotify currently-playing. Returns ``(body_dict, status_code)``.
    ``body_dict`` is ``None`` for HTTP 204 (no active playback).
    """
    with httpx.Client(timeout=15.0) as client:
        resp = client.get(
            SPOTIFY_CURRENTLY_PLAYING,
            headers={"Authorization": f"Bearer {access_token}"},
        )
    if resp.status_code == 204:
        return None, 204
    if resp.status_code == 401:
        return None, 401
    if resp.status_code != 200:
        return None, resp.status_code
    try:
        return resp.json(), 200
    except Exception:
        return None, resp.status_code


def fetch_recently_played(
    access_token: str, *, limit: int = 1
) -> tuple[Optional[dict[str, Any]], int]:
    """Most recent tracks from Spotify. Returns ``(body_dict, status_code)``."""
    with httpx.Client(timeout=15.0) as client:
        resp = client.get(
            SPOTIFY_RECENTLY_PLAYED,
            params={"limit": max(1, min(limit, 50))},
            headers={"Authorization": f"Bearer {access_token}"},
        )
    if resp.status_code == 401:
        return None, 401
    if resp.status_code != 200:
        return None, resp.status_code
    try:
        return resp.json(), 200
    except Exception:
        return None, resp.status_code


def parse_track_item(
    item: dict[str, Any],
    *,
    is_playing: bool = False,
    progress_ms: int = 0,
    progress_snapshot_ms: int | None = None,
) -> dict[str, Any]:
    """Normalize a Spotify track object into feed row fields."""
    if item.get("type") != "track":
        return {
            "song_title": "Playing something else",
            "artist_name": "Open Spotify for track details",
            "artwork_url": "",
            "is_playing": is_playing,
            "progress_ms": progress_ms,
            "duration_ms": 0,
            "progress_snapshot_ms": progress_snapshot_ms or 0,
            "music_source": "spotify",
        }

    artists = item.get("artists") or []
    artist_name = ", ".join(a.get("name", "") for a in artists if isinstance(a, dict)).strip() or "Unknown"

    album = item.get("album") or {}
    images = album.get("images") or []
    artwork_url = ""
    if images:
        sorted_imgs = sorted(
            (i for i in images if isinstance(i, dict) and i.get("url")),
            key=lambda i: int(i.get("width") or 0),
            reverse=True,
        )
        if sorted_imgs:
            artwork_url = str(sorted_imgs[0].get("url", ""))

    duration_ms = int(item.get("duration_ms") or 0)
    external_ids = item.get("external_ids")
    isrc: Optional[str] = None
    if isinstance(external_ids, dict):
        raw_isrc = external_ids.get("isrc")
        if raw_isrc:
            isrc = str(raw_isrc).strip() or None

    preview = item.get("preview_url")
    preview_url = str(preview).strip() if preview else None

    track_id = item.get("id")
    source_track_id = str(track_id).strip() if track_id else None

    album_title: Optional[str] = None
    spotify_album_id: Optional[str] = None
    if isinstance(album, dict):
        raw_album = album.get("name")
        if raw_album:
            album_title = str(raw_album).strip() or None
        raw_album_id = album.get("id")
        if raw_album_id:
            spotify_album_id = str(raw_album_id).strip() or None

    snap = progress_snapshot_ms
    if snap is None or snap <= 0:
        snap = 0

    return {
        "song_title": str(item.get("name") or "Unknown track"),
        "artist_name": artist_name,
        "artwork_url": artwork_url,
        "is_playing": is_playing,
        "progress_ms": progress_ms,
        "duration_ms": duration_ms,
        "progress_snapshot_ms": snap,
        "music_source": "spotify",
        "source_track_id": source_track_id,
        "isrc": isrc,
        "preview_url": preview_url,
        "album_title": album_title,
        "spotify_album_id": spotify_album_id,
    }


def parse_currently_playing_payload(payload: dict[str, Any]) -> dict[str, Any]:
    """Normalize Spotify currently-playing JSON into live-feed row fields."""
    item = payload.get("item")
    if not isinstance(item, dict):
        return {
            "song_title": "Nothing playing",
            "artist_name": "Start a track in Spotify",
            "artwork_url": "",
            "is_playing": bool(payload.get("is_playing")),
            "progress_ms": int(payload.get("progress_ms") or 0),
            "duration_ms": 0,
            "progress_snapshot_ms": int(payload.get("timestamp") or 0),
            "music_source": "spotify",
        }

    return parse_track_item(
        item,
        is_playing=bool(payload.get("is_playing")),
        progress_ms=int(payload.get("progress_ms") or 0),
        progress_snapshot_ms=int(payload.get("timestamp") or 0),
    )


def parse_recently_played_payload(payload: dict[str, Any]) -> Optional[dict[str, Any]]:
    """Return normalized track fields for the most recent item, or None."""
    items = payload.get("items")
    if not isinstance(items, list) or not items:
        return None
    entry = items[0]
    if not isinstance(entry, dict):
        return None
    track = entry.get("track")
    if not isinstance(track, dict):
        return None

    played_at_raw = entry.get("played_at")
    played_at_ms = 0
    if played_at_raw:
        raw = str(played_at_raw).strip()
        if raw.endswith("Z"):
            raw = raw[:-1] + "+00:00"
        try:
            played_at = datetime.fromisoformat(raw)
            if played_at.tzinfo is None:
                played_at = played_at.replace(tzinfo=timezone.utc)
            played_at_ms = int(played_at.timestamp() * 1000)
        except ValueError:
            played_at_ms = 0

    parsed = parse_track_item(
        track,
        is_playing=False,
        progress_ms=0,
        progress_snapshot_ms=played_at_ms or None,
    )
    if played_at_raw:
        parsed["played_at"] = str(played_at_raw)
    return parsed
