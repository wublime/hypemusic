"""Apple Music Catalog API client (developer JWT, server-side)."""

from __future__ import annotations

import os
import re
import time
from typing import Any, Optional

import httpx

from apple_music import mint_developer_token

APPLE_MUSIC_API_BASE = "https://api.music.apple.com/v1"


def _storefront() -> str:
    return (os.environ.get("APPLE_MUSIC_STOREFRONT") or "us").strip().lower() or "us"


def _normalize_name(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (name or "").lower())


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
        """Normalize Apple Music ``next`` links (absolute or ``/v1/...`` relative)."""
        link = (link or "").strip()
        if not link:
            return None
        if link.startswith("http"):
            return link
        if link.startswith("/v1/"):
            return link[3:]
        return link if link.startswith("/") else f"/{link}"

    def _get_json(self, path: str, *, params: dict[str, Any] | None = None) -> dict[str, Any]:
        token = self._bearer_token()
        url = f"{APPLE_MUSIC_API_BASE}{path}"
        with httpx.Client(timeout=25.0) as client:
            resp = client.get(
                url,
                headers={"Authorization": f"Bearer {token}"},
                params=params,
            )
        if resp.status_code != 200:
            return {}
        try:
            data = resp.json()
        except ValueError:
            return {}
        return data if isinstance(data, dict) else {}

    def search_artist_id(self, artist_name: str) -> Optional[str]:
        term = (artist_name or "").strip()
        if not term:
            return None
        sf = _storefront()
        payload = self._get_json(
            f"/catalog/{sf}/search",
            params={"term": term, "types": "artists", "limit": 5},
        )
        artists = payload.get("results", {}).get("artists", {}).get("data") or []
        target = _normalize_name(term)
        for item in artists:
            if not isinstance(item, dict):
                continue
            attrs = item.get("attributes") or {}
            if _normalize_name(attrs.get("name", "")) == target:
                return str(item.get("id") or "").strip() or None
        if artists and isinstance(artists[0], dict):
            return str(artists[0].get("id") or "").strip() or None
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
                token = self._bearer_token()
                with httpx.Client(timeout=25.0) as client:
                    resp = client.get(
                        resolved,
                        headers={"Authorization": f"Bearer {token}"},
                    )
                payload = resp.json() if resp.status_code == 200 else {}
            else:
                payload = self._get_json(resolved, params=params)
            for item in payload.get("data") or []:
                if not isinstance(item, dict):
                    continue
                attrs = item.get("attributes") or {}
                album_id = str(item.get("id") or "").strip()
                release = attrs.get("releaseDate") or ""
                images = attrs.get("artwork") or {}
                artwork_url = None
                if isinstance(images, dict) and images.get("url"):
                    artwork_url = str(images["url"]).replace("{w}", "300").replace("{h}", "300")
                out.append(
                    {
                        "apple_music_album_id": album_id,
                        "name": attrs.get("name", ""),
                        "release_date": release[:10] if release else "",
                        "url": attrs.get("url"),
                        "artwork_url": artwork_url,
                    }
                )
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
            attrs = item.get("attributes") or {}
            album_id = str(item.get("id") or "").strip()
            return {
                "apple_music_album_id": album_id,
                "name": attrs.get("name", ""),
                "url": attrs.get("url"),
            }
        return None


apple_music_catalog = AppleMusicCatalog()
