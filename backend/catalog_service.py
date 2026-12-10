"""Facade over Apple Music catalog (primary) with optional Spotify catalog fallback."""

from __future__ import annotations

import os
from typing import Any

from apple_music_catalog import apple_music_catalog
from catalog_album_dedupe import (
    dedupe_album_variants,
    dedupe_song_variants,
    filter_full_albums_only,
)
from spotify_service import spotify_service


def _spotify_catalog_enabled() -> bool:
    return os.environ.get("SPOTIFY_CATALOG_ENABLED", "0").strip().lower() in (
        "1",
        "true",
        "yes",
    )


def search_albums(query: str, *, limit: int = 10) -> list[dict[str, Any]]:
    fetch_limit = min(max(limit * 3, limit), 25)
    rows = apple_music_catalog.search_albums(query, limit=fetch_limit)
    rows = filter_full_albums_only(rows)
    return dedupe_album_variants(rows)[:limit]


def search_artists(query: str, *, limit: int = 10) -> list[dict[str, Any]]:
    return apple_music_catalog.search_artists(query, limit=limit)


def search_songs(query: str, *, limit: int = 10) -> list[dict[str, Any]]:
    fetch_limit = min(max(limit * 3, limit), 25)
    rows = apple_music_catalog.search_songs(query, limit=fetch_limit)
    return dedupe_song_variants(rows)[:limit]


def get_album(catalog_album_id: str) -> dict[str, Any]:
    return apple_music_catalog.get_album(catalog_album_id)


def get_artist(catalog_artist_id: str) -> dict[str, Any]:
    return apple_music_catalog.get_artist(catalog_artist_id)


def get_song(catalog_track_id: str) -> dict[str, Any]:
    return apple_music_catalog.get_song(catalog_track_id)


def list_artist_albums(apple_artist_id: str) -> list[dict[str, Any]]:
    rows = apple_music_catalog.list_artist_albums(apple_artist_id)
    rows = filter_full_albums_only(rows)
    return dedupe_album_variants(rows)


def search_albums_spotify_fallback(query: str, *, limit: int = 10) -> list[dict[str, Any]]:
    if not _spotify_catalog_enabled():
        return []
    return spotify_service.search_albums(query, limit=limit)
