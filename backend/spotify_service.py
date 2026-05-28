"""Spotify Web API access via Client Credentials Flow.

Server-to-server flow: the backend holds the client_id/secret, mints an
app-level access token (no user context), and uses it for endpoints that
don't need user data (search, audio features, etc.). Tokens last 1 hour
and are cached in-memory until they're close to expiring.
"""

from __future__ import annotations

import base64
import os
import threading
import time
from typing import Any, Optional

import httpx
from fastapi import HTTPException

SPOTIFY_TOKEN_URL = "https://accounts.spotify.com/api/token"
SPOTIFY_API_BASE = "https://api.spotify.com/v1"

# Refresh the cached token a minute before its real expiry to avoid races
# where we hand out a token that expires mid-request.
TOKEN_REFRESH_LEEWAY_SECONDS = 60


class SpotifyService:
    """Wraps Spotify's app-level (Client Credentials) API surface."""

    def __init__(
        self,
        client_id: Optional[str] = None,
        client_secret: Optional[str] = None,
    ) -> None:
        self._client_id = client_id or os.environ.get("SPOTIFY_CLIENT_ID")
        self._client_secret = client_secret or os.environ.get("SPOTIFY_CLIENT_SECRET")
        # FastAPI sync handlers run in a threadpool, so token mutation must be
        # guarded. We use a re-entrant-free lock on purpose: refresh paths
        # should never call get_access_token recursively.
        self._lock = threading.Lock()
        self._token: Optional[str] = None
        self._token_expires_at: float = 0.0

    # ------------------------------------------------------------------
    # Token management
    # ------------------------------------------------------------------

    def _require_credentials(self) -> None:
        if not self._client_id or not self._client_secret:
            raise HTTPException(
                status_code=503,
                detail="Spotify is not configured on the server",
            )

    def get_access_token(self) -> str:
        """Return a valid bearer token, refreshing if necessary."""
        with self._lock:
            now = time.time()
            if (
                self._token
                and now < self._token_expires_at - TOKEN_REFRESH_LEEWAY_SECONDS
            ):
                return self._token

            self._require_credentials()
            basic = base64.b64encode(
                f"{self._client_id}:{self._client_secret}".encode()
            ).decode()
            with httpx.Client(timeout=10.0) as client:
                resp = client.post(
                    SPOTIFY_TOKEN_URL,
                    headers={"Authorization": f"Basic {basic}"},
                    data={"grant_type": "client_credentials"},
                )
            if resp.status_code != 200:
                raise HTTPException(
                    status_code=502,
                    detail=f"Spotify token request failed: {resp.text}",
                )
            payload = resp.json()
            self._token = payload["access_token"]
            self._token_expires_at = now + int(payload.get("expires_in", 3600))
            return self._token

    def _invalidate_token(self) -> None:
        with self._lock:
            self._token = None
            self._token_expires_at = 0.0

    # ------------------------------------------------------------------
    # API surface
    # ------------------------------------------------------------------

    # Spotify's docs say `limit` accepts 1-50, but as of 2026 the live
    # `/v1/search` endpoint rejects anything above 10 with `{"status":400,
    # "message":"Invalid limit"}`. Default to 10 and clamp aggressively so
    # callers can't trip the cap by accident.
    SEARCH_MAX_LIMIT = 10

    def _call_search(
        self, query: str, type_: str, limit: int
    ) -> dict[str, Any]:
        """Low-level wrapper around `/v1/search`.

        Returns the raw JSON payload (caller picks the right sub-object,
        e.g. `albums`, `artists`, `tracks`). Returns ``{}`` for empty
        queries so callers can skip a network round-trip.
        """
        query = (query or "").strip()
        if not query:
            return {}

        clamped_limit = max(1, min(int(limit), self.SEARCH_MAX_LIMIT))
        last_error: str | None = None

        for attempt in range(3):
            token = self.get_access_token()
            try:
                with httpx.Client(timeout=20.0) as client:
                    resp = client.get(
                        f"{SPOTIFY_API_BASE}/search",
                        headers={"Authorization": f"Bearer {token}"},
                        params={"q": query, "type": type_, "limit": clamped_limit},
                    )
            except httpx.TimeoutException:
                last_error = "Spotify search timed out"
                time.sleep(0.25 * (attempt + 1))
                continue
            except httpx.HTTPError as exc:
                last_error = f"Spotify search network error: {exc}"
                time.sleep(0.25 * (attempt + 1))
                continue

            if resp.status_code == 401:
                self._invalidate_token()
                last_error = "Spotify auth expired"
                continue

            if resp.status_code in (502, 503, 504):
                detail = (resp.text or "").strip() or f"HTTP {resp.status_code}"
                last_error = f"Spotify search failed: {detail}"
                time.sleep(0.35 * (attempt + 1))
                continue

            if resp.status_code != 200:
                detail = (resp.text or "").strip() or f"HTTP {resp.status_code}"
                raise HTTPException(
                    status_code=502,
                    detail=f"Spotify search failed: {detail}",
                )

            try:
                return resp.json()
            except ValueError:
                last_error = "Spotify returned invalid JSON"
                time.sleep(0.25 * (attempt + 1))
                continue

        raise HTTPException(
            status_code=502,
            detail=last_error or "Spotify search failed",
        )

    def search_albums(self, query: str, limit: int = 10) -> list[dict[str, Any]]:
        """Search Spotify for albums. Returns simplified
        ``{name, artist, release_date, spotify_id, image_url}`` records.
        """
        payload = self._call_search(query, "album", limit)
        items = payload.get("albums", {}).get("items", []) if payload else []
        return [
            self._simplify_album(item)
            for item in items
            if isinstance(item, dict)
        ]

    def search_artists(self, query: str, limit: int = 10) -> list[dict[str, Any]]:
        """Search Spotify for artists. Returns simplified
        ``{name, spotify_id, image_url, genres, follower_count}`` records.
        """
        payload = self._call_search(query, "artist", limit)
        items = payload.get("artists", {}).get("items", []) if payload else []
        return [
            self._simplify_artist(item)
            for item in items
            if isinstance(item, dict)
        ]

    def get_track(self, spotify_id: str) -> dict[str, Any]:
        """Fetch a Spotify track as a simplified song record."""
        spotify_id = (spotify_id or "").strip()
        if not spotify_id:
            raise HTTPException(status_code=400, detail="Track id is required")
        payload = self._get_api_json(f"/tracks/{spotify_id}")
        if not isinstance(payload, dict):
            raise HTTPException(status_code=502, detail="Invalid track response from Spotify")
        return self._simplify_song(payload)

    def get_track_preview_url(self, spotify_id: str) -> Optional[str]:
        """Return Spotify's 30s ``preview_url`` for a track id, if available."""
        spotify_id = (spotify_id or "").strip()
        if not spotify_id:
            return None
        payload = self._get_api_json(f"/tracks/{spotify_id}")
        preview = payload.get("preview_url")
        if not preview:
            return None
        url = str(preview).strip()
        return url or None

    def get_album_track_count(self, spotify_id: str) -> int:
        """Return total tracks on a Spotify album (singles report 1)."""
        spotify_id = (spotify_id or "").strip()
        if not spotify_id:
            return 0
        payload = self._get_api_json(f"/albums/{spotify_id}")
        tracks = payload.get("tracks")
        if isinstance(tracks, dict):
            total = tracks.get("total")
            if isinstance(total, int) and total >= 0:
                return total
        items = tracks.get("items") if isinstance(tracks, dict) else None
        if isinstance(items, list):
            return len(items)
        return 0

    def get_album(self, spotify_id: str) -> dict[str, Any]:
        """Fetch a Spotify album and its full tracklist.

        Returns simplified ``{name, artist, release_date, spotify_id,
        image_url, tracks}`` where each track is
        ``{track_number, name, duration_ms}``.
        """
        spotify_id = (spotify_id or "").strip()
        if not spotify_id:
            raise HTTPException(status_code=400, detail="Album id is required")

        payload = self._get_api_json(f"/albums/{spotify_id}")
        tracks: list[dict[str, Any]] = []
        tracks_page = payload.get("tracks") or {}
        tracks.extend(self._simplify_album_tracks(tracks_page.get("items") or []))
        next_url = tracks_page.get("next")
        while next_url:
            page = self._get_absolute_json(next_url)
            tracks.extend(self._simplify_album_tracks(page.get("items") or []))
            next_url = page.get("next")

        artists = payload.get("artists") or []
        artist = ", ".join(a.get("name", "") for a in artists if isinstance(a, dict)) or "Unknown"
        artist_spotify_id = None
        if artists and isinstance(artists[0], dict):
            raw_id = artists[0].get("id")
            if raw_id:
                artist_spotify_id = str(raw_id)
        images = payload.get("images") or []
        image_url = None
        if images and isinstance(images[0], dict):
            image_url = images[0].get("url")

        return {
            "name": payload.get("name", ""),
            "artist": artist,
            "release_date": payload.get("release_date", ""),
            "spotify_id": payload.get("id", spotify_id),
            "image_url": image_url,
            "artist_spotify_id": artist_spotify_id,
            "tracks": tracks,
        }

    def get_artist(self, spotify_id: str) -> dict[str, Any]:
        """Fetch Spotify artist metadata for the detail sheet."""
        spotify_id = (spotify_id or "").strip()
        if not spotify_id:
            raise HTTPException(status_code=400, detail="Artist id is required")
        payload = self._get_api_json(f"/artists/{spotify_id}", not_found_label="Artist")
        images = payload.get("images") or []
        image_url = None
        if images and isinstance(images[0], dict):
            image_url = images[0].get("url")
        followers = (payload.get("followers") or {}).get("total")
        popularity = payload.get("popularity")
        return {
            "name": payload.get("name", ""),
            "spotify_id": payload.get("id", spotify_id),
            "image_url": image_url,
            "genres": list(payload.get("genres") or []),
            "follower_count": int(followers) if followers is not None else None,
            "popularity": int(popularity) if popularity is not None else None,
        }

    def get_artist_popular_albums(self, spotify_id: str, top_n: int = 8) -> list[dict[str, Any]]:
        """Studio albums for an artist, sorted by Spotify popularity (top ``top_n``)."""
        spotify_id = (spotify_id or "").strip()
        if not spotify_id:
            return []
        top_n = max(1, min(int(top_n), 20))

        albums_by_id: dict[str, dict[str, Any]] = {}
        path = (
            f"/artists/{spotify_id}/albums"
            "?include_groups=album&market=US&limit=10"
        )
        payload = self._get_api_json(path, not_found_label="Artist")
        items = payload.get("items") or []
        for item in items:
            if not isinstance(item, dict):
                continue
            aid = (item.get("id") or "").strip()
            if aid and aid not in albums_by_id:
                albums_by_id[aid] = item
        next_url = payload.get("next")
        while next_url and len(albums_by_id) < 30:
            page = self._get_absolute_json(next_url)
            for item in page.get("items") or []:
                if not isinstance(item, dict):
                    continue
                aid = (item.get("id") or "").strip()
                if aid and aid not in albums_by_id:
                    albums_by_id[aid] = item
            next_url = page.get("next")

        album_ids = list(albums_by_id.keys())[:30]
        if not album_ids:
            return []

        enriched: list[tuple[int, str, dict[str, Any]]] = []
        try:
            for offset in range(0, len(album_ids), 20):
                chunk = album_ids[offset : offset + 20]
                ids_param = ",".join(chunk)
                batch = self._get_api_json(f"/albums?ids={ids_param}")
                for item in batch.get("albums") or []:
                    if not isinstance(item, dict) or not item.get("id"):
                        continue
                    pop = item.get("popularity")
                    popularity = int(pop) if isinstance(pop, (int, float)) else 0
                    release = str(item.get("release_date") or "")
                    enriched.append((popularity, release, self._simplify_album(item)))
        except HTTPException:
            enriched = []

        if not enriched:
            fallback = [
                (
                    0,
                    str((albums_by_id[aid].get("release_date") or "")),
                    self._simplify_album(albums_by_id[aid]),
                )
                for aid in album_ids
            ]
            fallback.sort(key=lambda row: row[1], reverse=True)
            return [album for _, _, album in fallback[:top_n]]

        enriched.sort(key=lambda pair: (pair[0], pair[1]), reverse=True)
        return [album for _, _, album in enriched[:top_n]]

    def _get_api_json(self, path: str, *, not_found_label: str = "Album") -> dict[str, Any]:
        """GET ``/v1{path}`` with token refresh + transient retry."""
        path = path if path.startswith("/") else f"/{path}"
        last_error: str | None = None

        for attempt in range(3):
            token = self.get_access_token()
            try:
                with httpx.Client(timeout=20.0) as client:
                    resp = client.get(
                        f"{SPOTIFY_API_BASE}{path}",
                        headers={"Authorization": f"Bearer {token}"},
                    )
            except httpx.TimeoutException:
                last_error = "Spotify request timed out"
                time.sleep(0.25 * (attempt + 1))
                continue
            except httpx.HTTPError as exc:
                last_error = f"Spotify network error: {exc}"
                time.sleep(0.25 * (attempt + 1))
                continue

            if resp.status_code == 401:
                self._invalidate_token()
                last_error = "Spotify auth expired"
                continue

            if resp.status_code == 404:
                raise HTTPException(
                    status_code=404,
                    detail=f"{not_found_label} not found on Spotify",
                )

            if resp.status_code in (502, 503, 504):
                detail = (resp.text or "").strip() or f"HTTP {resp.status_code}"
                last_error = f"Spotify request failed: {detail}"
                time.sleep(0.35 * (attempt + 1))
                continue

            if resp.status_code != 200:
                detail = (resp.text or "").strip() or f"HTTP {resp.status_code}"
                raise HTTPException(
                    status_code=502,
                    detail=f"Spotify request failed: {detail}",
                )

            try:
                data = resp.json()
            except ValueError:
                last_error = "Spotify returned invalid JSON"
                time.sleep(0.25 * (attempt + 1))
                continue

            if not isinstance(data, dict):
                raise HTTPException(status_code=502, detail="Spotify returned unexpected payload")
            return data

        raise HTTPException(
            status_code=502,
            detail=last_error or "Spotify request failed",
        )

    def _get_absolute_json(self, url: str) -> dict[str, Any]:
        """Follow a Spotify paging ``next`` URL."""
        last_error: str | None = None
        for attempt in range(3):
            token = self.get_access_token()
            try:
                with httpx.Client(timeout=20.0) as client:
                    resp = client.get(
                        url,
                        headers={"Authorization": f"Bearer {token}"},
                    )
            except httpx.TimeoutException:
                last_error = "Spotify request timed out"
                time.sleep(0.25 * (attempt + 1))
                continue
            except httpx.HTTPError as exc:
                last_error = f"Spotify network error: {exc}"
                time.sleep(0.25 * (attempt + 1))
                continue

            if resp.status_code == 401:
                self._invalidate_token()
                last_error = "Spotify auth expired"
                continue

            if resp.status_code != 200:
                detail = (resp.text or "").strip() or f"HTTP {resp.status_code}"
                raise HTTPException(
                    status_code=502,
                    detail=f"Spotify request failed: {detail}",
                )

            try:
                data = resp.json()
            except ValueError:
                last_error = "Spotify returned invalid JSON"
                time.sleep(0.25 * (attempt + 1))
                continue

            if not isinstance(data, dict):
                raise HTTPException(status_code=502, detail="Spotify returned unexpected payload")
            return data

        raise HTTPException(
            status_code=502,
            detail=last_error or "Spotify request failed",
        )

    @staticmethod
    def _simplify_album_tracks(items: list[Any]) -> list[dict[str, Any]]:
        out: list[dict[str, Any]] = []
        for item in items:
            if not isinstance(item, dict):
                continue
            out.append(
                {
                    "track_number": int(item.get("track_number") or 0),
                    "name": item.get("name", ""),
                    "duration_ms": int(item.get("duration_ms") or 0),
                }
            )
        return out

    def search_songs(self, query: str, limit: int = 10) -> list[dict[str, Any]]:
        """Search Spotify for tracks (we surface them as "songs").

        Returns simplified ``{name, artist, album, release_date, spotify_id,
        image_url, preview_url, duration_ms}`` records.
        """
        payload = self._call_search(query, "track", limit)
        items = payload.get("tracks", {}).get("items", []) if payload else []
        return [
            self._simplify_song(item)
            for item in items
            if isinstance(item, dict)
        ]

    # ------------------------------------------------------------------
    # Item-shape helpers
    # ------------------------------------------------------------------

    @staticmethod
    def _simplify_album(item: dict[str, Any]) -> dict[str, Any]:
        artists = item.get("artists") or []
        artist = ", ".join(a.get("name", "") for a in artists) or "Unknown"
        images = item.get("images") or []
        image_url = None
        if images and isinstance(images[0], dict):
            image_url = images[0].get("url")
        return {
            "name": item.get("name", ""),
            "artist": artist,
            "release_date": item.get("release_date", ""),
            "spotify_id": item.get("id", ""),
            "image_url": image_url,
        }

    @staticmethod
    def _simplify_artist(item: dict[str, Any]) -> dict[str, Any]:
        images = item.get("images") or []
        image_url = None
        if images and isinstance(images[0], dict):
            image_url = images[0].get("url")
        followers = (item.get("followers") or {}).get("total")
        return {
            "name": item.get("name", ""),
            "spotify_id": item.get("id", ""),
            "image_url": image_url,
            "genres": list(item.get("genres") or []),
            "follower_count": int(followers) if followers is not None else None,
        }

    @staticmethod
    def _simplify_song(item: dict[str, Any]) -> dict[str, Any]:
        artists = item.get("artists") or []
        artist = ", ".join(a.get("name", "") for a in artists) or "Unknown"
        album = item.get("album") or {}
        album_images = album.get("images") or []
        image_url = None
        if album_images and isinstance(album_images[0], dict):
            image_url = album_images[0].get("url")
        album_id = album.get("id")
        return {
            "name": item.get("name", ""),
            "artist": artist,
            "album": album.get("name", ""),
            "release_date": album.get("release_date", ""),
            "spotify_id": item.get("id", ""),
            "spotify_album_id": str(album_id).strip() if album_id else "",
            "image_url": image_url,
            "preview_url": item.get("preview_url"),
            "duration_ms": int(item.get("duration_ms") or 0),
        }


# Shared instance used by FastAPI handlers. Safe to import at module scope
# because credentials are pulled lazily from `os.environ` at construction time
# (which runs after `python-dotenv` has loaded the .env via uvicorn startup).
spotify_service = SpotifyService()
