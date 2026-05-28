"""Apple Music API calls on behalf of a linked user (music user token)."""

from __future__ import annotations

import os
from datetime import datetime, timezone
from typing import Any, Optional

import httpx
from fastapi import HTTPException

from apple_music import mint_developer_token
from models import User

APPLE_RECENT_TRACKS_URL = "https://api.music.apple.com/v1/me/recent/played/tracks"
HISTORY_SYNC_MIN_INTERVAL_SECONDS = 15 * 60


def _catalog_storefront() -> str:
    return (os.environ.get("APPLE_MUSIC_STOREFRONT") or "us").strip().lower() or "us"


def _format_artwork_template(url: str) -> str:
    return (
        url.replace("{w}", "600")
        .replace("{h}", "600")
        .replace("{f}", "jpg")
    )


def _artwork_url_from_attributes(attributes: dict[str, Any]) -> str:
    artwork = attributes.get("artwork")
    if not isinstance(artwork, dict):
        return ""
    raw = artwork.get("url")
    if not raw:
        return ""
    return _format_artwork_template(str(raw))


def fetch_catalog_song_artwork_url(song_id: str) -> Optional[str]:
    """Public HTTPS artwork for a catalog song id (no music-user token required)."""
    sid = (song_id or "").strip()
    if not sid:
        return None
    try:
        developer = mint_developer_token()
    except HTTPException:
        return None

    storefront = _catalog_storefront()
    url = f"https://api.music.apple.com/v1/catalog/{storefront}/songs/{sid}"
    try:
        with httpx.Client(timeout=15.0) as client:
            resp = client.get(url, headers={"Authorization": f"Bearer {developer}"})
    except Exception:
        return None
    if resp.status_code != 200:
        return None
    try:
        payload = resp.json()
    except Exception:
        return None
    data = payload.get("data")
    if not isinstance(data, list) or not data:
        return None
    item = data[0]
    if not isinstance(item, dict):
        return None
    attributes = item.get("attributes")
    if not isinstance(attributes, dict):
        return None
    resolved = _artwork_url_from_attributes(attributes)
    return resolved or None


def shareable_artwork_url(
    raw: str | None,
    *,
    catalog_song_id: str | None = None,
) -> str:
    """Return an HTTPS artwork URL safe for other users' clients to load."""
    url = (raw or "").strip()
    lowered = url.lower()
    if lowered.startswith("https://") or lowered.startswith("http://"):
        if "{w}" in url or "{h}" in url:
            return _format_artwork_template(url)
        return url
    sid = (catalog_song_id or "").strip()
    if sid:
        resolved = fetch_catalog_song_artwork_url(sid)
        if resolved:
            return resolved
    return ""


def fetch_recent_played_track(music_user_token: str) -> Optional[dict[str, Any]]:
    """Return normalized fields for the most recent track, or None if unavailable."""
    token = music_user_token.strip()
    if not token:
        return None

    developer = mint_developer_token()
    with httpx.Client(timeout=20.0) as client:
        resp = client.get(
            APPLE_RECENT_TRACKS_URL,
            params={"limit": 1},
            headers={
                "Authorization": f"Bearer {developer}",
                "Music-User-Token": token,
            },
        )

    if resp.status_code == 401:
        raise HTTPException(
            status_code=502,
            detail="Apple Music session expired — reconnect in Profile",
        )
    if resp.status_code != 200:
        return None

    try:
        payload = resp.json()
    except Exception:
        return None

    data = payload.get("data")
    if not isinstance(data, list) or not data:
        return None

    item = data[0]
    if not isinstance(item, dict) or item.get("type") != "songs":
        return None

    attributes = item.get("attributes")
    if not isinstance(attributes, dict):
        return None

    song_id = item.get("id")
    source_track_id = str(song_id).strip() if song_id else None
    duration_ms = attributes.get("durationInMillis")
    duration = int(duration_ms) if duration_ms is not None else None

    previews = attributes.get("previews")
    preview_url: Optional[str] = None
    if isinstance(previews, list) and previews:
        first = previews[0]
        if isinstance(first, dict) and first.get("url"):
            preview_url = str(first["url"]).strip() or None

    isrc_raw = attributes.get("isrc")
    isrc = str(isrc_raw).strip() if isrc_raw else None

    album_raw = attributes.get("albumName")
    album_title = str(album_raw).strip() if album_raw else None

    return {
        "song_title": str(attributes.get("name") or "Unknown track"),
        "artist_name": str(attributes.get("artistName") or "Unknown artist"),
        "artwork_url": _artwork_url_from_attributes(attributes),
        "duration_ms": duration,
        "source_track_id": source_track_id,
        "isrc": isrc,
        "preview_url": preview_url,
        "album_title": album_title,
    }


def apply_history_to_user(user: User, track: dict[str, Any], *, synced_at: datetime) -> None:
    user.apple_history_song_title = track["song_title"]
    user.apple_history_artist_name = track["artist_name"]
    user.apple_history_artwork_url = track.get("artwork_url") or ""
    user.apple_history_duration_ms = track.get("duration_ms")
    user.apple_history_source_track_id = track.get("source_track_id")
    user.apple_history_isrc = track.get("isrc")
    user.apple_history_preview_url = track.get("preview_url")
    user.apple_history_album_title = track.get("album_title")
    user.apple_history_synced_at = synced_at


def should_refresh_apple_history(user: User, *, min_interval_seconds: int) -> bool:
    synced = user.apple_history_synced_at
    if synced is None:
        return True
    if synced.tzinfo is None:
        synced = synced.replace(tzinfo=timezone.utc)
    age = (datetime.now(timezone.utc) - synced).total_seconds()
    return age >= min_interval_seconds


def sync_apple_listening_history(user: User, *, min_interval_seconds: int = HISTORY_SYNC_MIN_INTERVAL_SECONDS) -> bool:
    """Fetch recent track from Apple and cache on user. Returns True if cache updated."""
    if not user.apple_music_user_token:
        return False
    if not should_refresh_apple_history(user, min_interval_seconds=min_interval_seconds):
        return False

    track = fetch_recent_played_track(user.apple_music_user_token)
    if not track:
        return False

    apply_history_to_user(user, track, synced_at=datetime.now(timezone.utc))
    return True
