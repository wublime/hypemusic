"""Cross-service catalog linking (Apple primary → optional Spotify enrichment)."""

from __future__ import annotations

import logging
import os
from typing import Any, Optional

from apple_music_catalog import apple_music_catalog
from models import CatalogRelease
from spotify_service import spotify_service

logger = logging.getLogger(__name__)

_enrichment_calls = 0
_enrichment_cap = int(os.environ.get("SPOTIFY_ENRICHMENT_DAILY_CAP", "200"))


def _enrichment_enabled() -> bool:
    return os.environ.get("SPOTIFY_ENRICHMENT_ENABLED", "1").strip().lower() in (
        "1",
        "true",
        "yes",
    )


def _can_enrich() -> bool:
    global _enrichment_calls
    if not _enrichment_enabled():
        return False
    if _enrichment_cap <= 0:
        return True
    return _enrichment_calls < _enrichment_cap


def _record_enrichment() -> None:
    global _enrichment_calls
    _enrichment_calls += 1


def resolve_spotify_album_by_upc(upc: str) -> Optional[dict[str, str]]:
    """Return {spotify_album_id, spotify_url} if found."""
    code = (upc or "").strip()
    if not code or not _can_enrich():
        return None
    try:
        _record_enrichment()
        results = spotify_service.search_albums(f"upc:{code}", limit=5)
    except Exception as exc:
        logger.warning("Spotify UPC search failed for %s: %s", code, exc)
        return None
    for item in results:
        aid = (item.get("spotify_id") or "").strip()
        if aid:
            return {
                "spotify_album_id": aid,
                "spotify_url": f"https://open.spotify.com/album/{aid}",
            }
    return None


def resolve_spotify_album_by_metadata(
    *,
    title: str,
    artist: str,
    release_date: str | None = None,
) -> Optional[dict[str, str]]:
    if not _can_enrich():
        return None
    query = f"{title} {artist}".strip()
    if not query:
        return None
    try:
        _record_enrichment()
        results = spotify_service.search_albums(query, limit=8)
    except Exception as exc:
        logger.warning("Spotify album search failed for %r: %s", query, exc)
        return None
    title_l = title.lower()
    artist_l = artist.lower()
    for item in results:
        name = (item.get("name") or "").lower()
        art = (item.get("artist") or "").lower()
        if title_l not in name and name not in title_l:
            continue
        if artist_l not in art and art not in artist_l:
            continue
        if release_date:
            rd = (item.get("release_date") or "")[:10]
            if rd and rd != release_date[:10]:
                continue
        aid = (item.get("spotify_id") or "").strip()
        if aid:
            return {
                "spotify_album_id": aid,
                "spotify_url": f"https://open.spotify.com/album/{aid}",
            }
    return None


def enrich_catalog_release_spotify(catalog: CatalogRelease) -> bool:
    """Best-effort Spotify IDs on a catalog row. Returns True if updated."""
    if catalog.spotify_album_id and catalog.spotify_url:
        return False
    upc = (catalog.upc or "").strip()
    if not upc:
        upc = apple_music_catalog.get_album_upc(catalog.apple_music_album_id) or ""
        if upc:
            catalog.upc = upc

    resolved: Optional[dict[str, str]] = None
    if upc:
        resolved = resolve_spotify_album_by_upc(upc)
    if resolved is None:
        resolved = resolve_spotify_album_by_metadata(
            title=catalog.release_title,
            artist=catalog.artist_name,
            release_date=catalog.release_date.isoformat() if catalog.release_date else None,
        )
    if not resolved:
        return False
    catalog.spotify_album_id = resolved.get("spotify_album_id") or catalog.spotify_album_id
    catalog.spotify_url = resolved.get("spotify_url") or catalog.spotify_url
    return True


def resolve_spotify_artist_id(artist_name: str) -> Optional[str]:
    if not _can_enrich():
        return None
    try:
        _record_enrichment()
        results = spotify_service.search_artists(artist_name, limit=5)
    except Exception as exc:
        logger.warning("Spotify artist search failed for %r: %s", artist_name, exc)
        return None
    if results:
        return (results[0].get("spotify_id") or "").strip() or None
    return None


def resolve_album_streaming_links(
    *,
    apple_music_album_id: str,
    title: str,
    artist: str,
    release_date: str | None = None,
    upc: str | None = None,
    apple_music_url: str | None = None,
) -> dict[str, Optional[str]]:
    """Apple + optional Spotify URLs for album detail and deep links."""
    aid = (apple_music_album_id or "").strip()
    apple_url = (apple_music_url or "").strip() or None
    if not apple_url and aid:
        sf = (os.environ.get("APPLE_MUSIC_STOREFRONT") or "us").strip().lower() or "us"
        apple_url = f"https://music.apple.com/{sf}/album/id{aid}"

    code = (upc or "").strip()
    if not code and aid:
        try:
            code = apple_music_catalog.get_album_upc(aid) or ""
        except Exception:
            code = ""

    resolved: Optional[dict[str, str]] = None
    if code:
        resolved = resolve_spotify_album_by_upc(code)
    if resolved is None:
        resolved = resolve_spotify_album_by_metadata(
            title=title,
            artist=artist,
            release_date=release_date,
        )

    spotify_album_id: Optional[str] = None
    spotify_url: Optional[str] = None
    if resolved:
        spotify_album_id = resolved.get("spotify_album_id") or None
        spotify_url = resolved.get("spotify_url") or None

    return {
        "apple_music_album_id": aid or None,
        "apple_music_url": apple_url,
        "spotify_album_id": spotify_album_id,
        "spotify_url": spotify_url,
    }
