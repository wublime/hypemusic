"""Apple Music Catalog API client (developer JWT, server-side)."""

from __future__ import annotations

import logging
import os
import re
import time
from typing import Any, Optional

import httpx

from apple_music import mint_developer_token

logger = logging.getLogger(__name__)

APPLE_MUSIC_API_BASE = "https://api.music.apple.com/v1"
_MIN_REQUEST_INTERVAL = float(os.environ.get("APPLE_MUSIC_MIN_REQUEST_INTERVAL_SEC", "0.2"))
_MAX_ATTEMPTS = int(os.environ.get("APPLE_MUSIC_MAX_ATTEMPTS", "5"))
_last_request_at: float = 0.0


def _storefront() -> str:
    return (os.environ.get("APPLE_MUSIC_STOREFRONT") or "us").strip().lower() or "us"


def _normalize_name(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (name or "").lower())


def _pace_request() -> None:
    global _last_request_at
    now = time.monotonic()
    wait = _MIN_REQUEST_INTERVAL - (now - _last_request_at)
    if wait > 0:
        time.sleep(wait)
    _last_request_at = time.monotonic()


def _artwork_url(artwork: dict[str, Any] | None, *, size: int = 300) -> str | None:
    if not isinstance(artwork, dict):
        return None
    raw = artwork.get("url")
    if not raw:
        return None
    return (
        str(raw)
        .replace("{w}", str(size))
        .replace("{h}", str(size))
        .replace("{f}", "jpg")
    )


def _parse_album_type(attrs: dict[str, Any]) -> str:
    """Map Apple record types to TapIn album_type (album | single)."""
    is_single = attrs.get("isSingle")
    if is_single is True:
        return "single"
    record = (attrs.get("recordLabel") or "").lower()
    name = (attrs.get("name") or "").lower()
    if "single" in name and "album" not in name:
        return "single"
    return "album"


def _simplify_album_item(item: dict[str, Any], *, artist_name: str | None = None) -> dict[str, Any]:
    attrs = item.get("attributes") or {}
    album_id = str(item.get("id") or "").strip()
    release = attrs.get("releaseDate") or ""
    artists = attrs.get("artistName") or artist_name or ""
    content_rating = (attrs.get("contentRating") or "").strip().lower() or None
    return {
        "apple_music_album_id": album_id,
        "name": attrs.get("name", ""),
        "artist": artists,
        "release_date": release[:10] if release else "",
        "image_url": _artwork_url(attrs.get("artwork")),
        "url": attrs.get("url"),
        "album_type": _parse_album_type(attrs),
        "upc": (attrs.get("upc") or "").strip() or None,
        "content_rating": content_rating,
    }


def _simplify_artist_item(item: dict[str, Any]) -> dict[str, Any]:
    attrs = item.get("attributes") or {}
    return {
        "name": attrs.get("name", ""),
        "spotify_id": str(item.get("id") or "").strip(),
        "apple_music_artist_id": str(item.get("id") or "").strip(),
        "image_url": _artwork_url(attrs.get("artwork")),
        "genres": list(attrs.get("genreNames") or [])[:8],
        "follower_count": None,
    }


def _album_id_from_song_item(item: dict[str, Any]) -> str:
    relationships = item.get("relationships") or {}
    albums = (relationships.get("albums") or {}).get("data") or []
    if albums and isinstance(albums[0], dict):
        return str(albums[0].get("id") or "").strip()
    return ""


def _simplify_song_item(item: dict[str, Any]) -> dict[str, Any]:
    attrs = item.get("attributes") or {}
    album_name = attrs.get("albumName") or ""
    album_id = _album_id_from_song_item(item)
    release = attrs.get("releaseDate") or ""
    previews = attrs.get("previews") or []
    preview_url = None
    if isinstance(previews, list) and previews:
        first = previews[0]
        if isinstance(first, dict) and first.get("url"):
            preview_url = str(first["url"])
    content_rating = (attrs.get("contentRating") or "").strip().lower() or None
    return {
        "name": attrs.get("name", ""),
        "artist": attrs.get("artistName", ""),
        "album": album_name,
        "release_date": release[:10] if release else "",
        "spotify_id": str(item.get("id") or "").strip(),
        "apple_music_song_id": str(item.get("id") or "").strip(),
        "spotify_album_id": album_id,
        "apple_music_album_id": album_id,
        "image_url": _artwork_url(attrs.get("artwork")),
        "preview_url": preview_url,
        "duration_ms": int(attrs.get("durationInMillis") or 0),
        "isrc": (attrs.get("isrc") or "").strip() or None,
        "content_rating": content_rating,
    }


class AppleMusicCatalog:
    """Catalog search and artist discography for release polling."""

    def __init__(self) -> None:
        self._token: Optional[str] = None
        self._token_expires_at: float = 0.0

    def _bearer_token(self) -> str:
        now = time.time()
        if self._token and now < self._token_expires_at - 300:
            return self._token
        self._token = mint_developer_token()
        self._token_expires_at = now + 60 * 60 * 11
        return self._token

    @staticmethod
    def _resolve_pagination_path(link: str) -> str | None:
        link = (link or "").strip()
        if not link:
            return None
        if link.startswith("http"):
            return link
        if link.startswith("/v1/"):
            return link[3:]
        return link if link.startswith("/") else f"/{link}"

    def _request(
        self,
        path: str,
        *,
        params: dict[str, Any] | None = None,
        absolute_url: str | None = None,
    ) -> tuple[int, dict[str, Any]]:
        last_status = 0
        for attempt in range(_MAX_ATTEMPTS):
            _pace_request()
            token = self._bearer_token()
            url = absolute_url or f"{APPLE_MUSIC_API_BASE}{path}"
            try:
                with httpx.Client(timeout=25.0) as client:
                    resp = client.get(
                        url,
                        headers={"Authorization": f"Bearer {token}"},
                        params=None if absolute_url else params,
                    )
            except httpx.HTTPError as exc:
                logger.warning("Apple Music HTTP error: %s", exc)
                if attempt + 1 >= _MAX_ATTEMPTS:
                    return 0, {}
                time.sleep(min(2**attempt, 8))
                continue

            last_status = resp.status_code
            if resp.status_code == 429:
                retry_after = int(resp.headers.get("Retry-After", "2") or 2)
                time.sleep(min(max(retry_after, 1), 30))
                continue
            if resp.status_code != 200:
                return resp.status_code, {}

            try:
                data = resp.json()
            except ValueError:
                return resp.status_code, {}
            return resp.status_code, data if isinstance(data, dict) else {}

        return last_status, {}

    def _get_json(self, path: str, *, params: dict[str, Any] | None = None) -> dict[str, Any]:
        _, data = self._request(path, params=params)
        return data

    def search_artist_id(self, artist_name: str) -> Optional[str]:
        term = (artist_name or "").strip()
        if not term:
            return None
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/search",
            params={"term": term, "types": "artists", "limit": 10},
        )
        artists = payload.get("results", {}).get("artists", {}).get("data") or []
        target = _normalize_name(term)
        exact: list[str] = []
        for item in artists:
            if not isinstance(item, dict):
                continue
            attrs = item.get("attributes") or {}
            aid = str(item.get("id") or "").strip()
            if not aid:
                continue
            if _normalize_name(attrs.get("name", "")) == target:
                exact.append(aid)
        if len(exact) == 1:
            return exact[0]
        if len(exact) > 1:
            logger.warning("Ambiguous Apple artist match for %r: %s", term, exact)
            return exact[0]
        if artists and isinstance(artists[0], dict):
            fallback_id = str(artists[0].get("id") or "").strip() or None
            if fallback_id:
                logger.info("Apple artist fallback (no exact match) for %r -> %s", term, fallback_id)
            return fallback_id
        return None

    def search_artists(self, query: str, *, limit: int = 10) -> list[dict[str, Any]]:
        term = (query or "").strip()
        if not term:
            return []
        limit = max(1, min(int(limit), 25))
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/search",
            params={"term": term, "types": "artists", "limit": limit},
        )
        out: list[dict[str, Any]] = []
        for item in payload.get("results", {}).get("artists", {}).get("data") or []:
            if isinstance(item, dict):
                out.append(_simplify_artist_item(item))
        return out

    def search_albums(self, query: str, *, limit: int = 10) -> list[dict[str, Any]]:
        term = (query or "").strip()
        if not term:
            return []
        limit = max(1, min(int(limit), 25))
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/search",
            params={"term": term, "types": "albums", "limit": limit},
        )
        out: list[dict[str, Any]] = []
        for item in payload.get("results", {}).get("albums", {}).get("data") or []:
            if isinstance(item, dict):
                row = _simplify_album_item(item)
                out.append(
                    {
                        "name": row["name"],
                        "artist": row["artist"],
                        "release_date": row["release_date"],
                        "spotify_id": row["apple_music_album_id"],
                        "image_url": row["image_url"],
                        "album_type": row.get("album_type", "album"),
                        "content_rating": row.get("content_rating"),
                    }
                )
        return out

    def search_songs(self, query: str, *, limit: int = 10) -> list[dict[str, Any]]:
        term = (query or "").strip()
        if not term:
            return []
        limit = max(1, min(int(limit), 25))
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/search",
            params={"term": term, "types": "songs", "limit": limit},
        )
        out: list[dict[str, Any]] = []
        for item in payload.get("results", {}).get("songs", {}).get("data") or []:
            if isinstance(item, dict):
                row = _simplify_song_item(item)
                out.append(
                    {
                        "name": row["name"],
                        "artist": row["artist"],
                        "album": row["album"],
                        "release_date": row["release_date"],
                        "spotify_id": row["apple_music_song_id"],
                        "spotify_album_id": row.get("apple_music_album_id") or "",
                        "image_url": row["image_url"],
                        "preview_url": row["preview_url"],
                        "duration_ms": row["duration_ms"],
                        "content_rating": row.get("content_rating"),
                    }
                )
        return out

    def get_artist(self, apple_artist_id: str) -> dict[str, Any]:
        aid = (apple_artist_id or "").strip()
        if not aid:
            raise ValueError("artist id is required")
        sf = _storefront()
        payload = self._get_json(f"/catalog/{sf}/artists/{aid}")
        data = payload.get("data") or []
        if not data or not isinstance(data[0], dict):
            raise ValueError("artist not found")
        return _simplify_artist_item(data[0])

    def get_album(self, apple_album_id: str) -> dict[str, Any]:
        aid = (apple_album_id or "").strip()
        if not aid:
            raise ValueError("album id is required")
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/albums/{aid}",
            params={"include": "tracks"},
        )
        data = payload.get("data") or []
        if not data or not isinstance(data[0], dict):
            raise ValueError("album not found")
        item = data[0]
        attrs = item.get("attributes") or {}
        base = _simplify_album_item(item)
        tracks: list[dict[str, Any]] = []
        relationships = item.get("relationships") or {}
        track_data = (relationships.get("tracks") or {}).get("data") or []
        for index, track in enumerate(track_data, start=1):
            if not isinstance(track, dict):
                continue
            tattrs = track.get("attributes") or {}
            tracks.append(
                {
                    "track_number": int(tattrs.get("trackNumber") or index),
                    "name": tattrs.get("name", ""),
                    "duration_ms": int(tattrs.get("durationInMillis") or 0),
                }
            )
        artist_id = None
        artists_rel = (relationships.get("artists") or {}).get("data") or []
        if artists_rel and isinstance(artists_rel[0], dict):
            artist_id = str(artists_rel[0].get("id") or "").strip() or None
        return {
            "name": base["name"],
            "artist": base["artist"],
            "release_date": base["release_date"],
            "spotify_id": base["apple_music_album_id"],
            "image_url": base["image_url"],
            "artist_spotify_id": artist_id,
            "album_type": base.get("album_type", "album"),
            "upc": base.get("upc"),
            "url": base.get("url"),
            "tracks": tracks,
        }

    def get_album_upc(self, apple_album_id: str) -> Optional[str]:
        aid = (apple_album_id or "").strip()
        if not aid:
            return None
        sf = _storefront()
        payload = self._get_json(f"/catalog/{sf}/albums/{aid}")
        data = payload.get("data") or []
        if not data or not isinstance(data[0], dict):
            return None
        attrs = data[0].get("attributes") or {}
        upc = (attrs.get("upc") or "").strip()
        return upc or None

    def get_song(self, apple_song_id: str) -> dict[str, Any]:
        sid = (apple_song_id or "").strip()
        if not sid:
            raise ValueError("song id is required")
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/songs/{sid}",
            params={"include": "albums"},
        )
        data = payload.get("data") or []
        if not data or not isinstance(data[0], dict):
            raise ValueError("song not found")
        row = _simplify_song_item(data[0])
        return {
            "name": row["name"],
            "artist": row["artist"],
            "album": row["album"],
            "release_date": row["release_date"],
            "spotify_id": row["apple_music_song_id"],
            "spotify_album_id": row.get("apple_music_album_id") or "",
            "image_url": row["image_url"],
            "preview_url": row["preview_url"],
            "duration_ms": row["duration_ms"],
        }

    def find_song_by_isrc(self, isrc: str) -> Optional[dict[str, Any]]:
        code = (isrc or "").strip().upper()
        if not code:
            return None
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/songs",
            params={"filter[isrc]": code},
        )
        for item in payload.get("data") or []:
            if isinstance(item, dict):
                return _simplify_song_item(item)
        return None

    def list_artist_albums(self, apple_artist_id: str) -> list[dict[str, Any]]:
        aid = (apple_artist_id or "").strip()
        if not aid:
            return []
        sf = _storefront()
        out: list[dict[str, Any]] = []
        path: str | None = f"/catalog/{sf}/artists/{aid}/albums"
        params: dict[str, Any] | None = {"limit": 100}
        while path and len(out) < 200:
            resolved = self._resolve_pagination_path(path)
            if not resolved:
                break
            if resolved.startswith("http"):
                _, payload = self._request("", absolute_url=resolved)
            else:
                _, payload = self._request(resolved, params=params)
            for item in payload.get("data") or []:
                if not isinstance(item, dict):
                    continue
                row = _simplify_album_item(item)
                if not row["apple_music_album_id"]:
                    continue
                if not row.get("url"):
                    row["url"] = f"https://music.apple.com/{sf}/album/id{row['apple_music_album_id']}"
                out.append(row)
            path = self._resolve_pagination_path(payload.get("next") or "")
            params = None
        return out

    def find_album_by_upc(self, upc: str) -> Optional[dict[str, Any]]:
        code = (upc or "").strip()
        if not code:
            return None
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/albums",
            params={"filter[upc]": code},
        )
        for item in payload.get("data") or []:
            if not isinstance(item, dict):
                continue
            return _simplify_album_item(item)
        return None


apple_music_catalog = AppleMusicCatalog()
