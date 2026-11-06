"""Collapse explicit/clean duplicate album and song variants in catalog lists."""

from __future__ import annotations

import re
from typing import Any, Callable

_VERSION_SUFFIX = re.compile(
    r"""
    \s*[\(\[]
        (?:explicit(?:\s+version)?|clean(?:\s+version)?|edited(?:\s+version)?)
    [\)\]]
    |\s*-\s*(?:explicit|clean)(?:\s+version)?
    |\s+explicit\s+version\s*$
    """,
    re.IGNORECASE | re.VERBOSE,
)

_SINGLE_LABEL_SUFFIX = re.compile(
    r"\s*[\(\[]?\s*-?\s*single\s*[\)\]]?\s*$",
    re.IGNORECASE,
)


def _normalize_name(name: str) -> str:
    return re.sub(r"[^a-z0-9]+", "", (name or "").lower())


def base_album_title(name: str) -> str:
    """Strip explicit/clean/edited and single markers for duplicate grouping."""
    title = (name or "").strip()
    while title:
        stripped = _VERSION_SUFFIX.sub("", title).strip()
        if stripped == title:
            break
        title = stripped
    title = _SINGLE_LABEL_SUFFIX.sub("", title).strip()
    return title


def _content_rating(item: dict[str, Any]) -> str:
    raw = item.get("content_rating") or item.get("contentRating") or ""
    return str(raw).strip().lower()


def is_explicit_item(item: dict[str, Any]) -> bool:
    rating = _content_rating(item)
    if rating == "explicit":
        return True
    name = (item.get("name") or "").lower()
    return "explicit" in name and "clean" not in name and "edited" not in name


def is_clean_item(item: dict[str, Any]) -> bool:
    rating = _content_rating(item)
    if rating in ("clean", "edited"):
        return True
    name = (item.get("name") or "").lower()
    if "clean" in name or "edited" in name:
        return True
    return False


def is_single_album(album: dict[str, Any]) -> bool:
    album_type = (album.get("album_type") or "").strip().lower()
    if album_type == "single":
        return True
    name = (album.get("name") or "").lower()
    if "single" in name and "album" not in name:
        return True
    return False


def is_full_album(album: dict[str, Any]) -> bool:
    """True for LPs; false for singles (including '- Single' releases)."""
    return not is_single_album(album)


def filter_full_albums_only(albums: list[dict[str, Any]]) -> list[dict[str, Any]]:
    return [album for album in albums if is_full_album(album)]


def is_single_song(song: dict[str, Any]) -> bool:
    track = base_album_title(str(song.get("name") or ""))
    parent = base_album_title(str(song.get("album") or ""))
    if track and parent and _normalize_name(track) == _normalize_name(parent):
        return True
    parent_lower = (song.get("album") or "").lower()
    return "single" in parent_lower and "album" not in parent_lower


def _variant_preference_rank(item: dict[str, Any]) -> int:
    if is_explicit_item(item):
        return 2
    if is_clean_item(item):
        return 0
    return 1


def album_variant_key(album: dict[str, Any]) -> str:
    """Group by artist + canonical title (explicit/clean/edition variants collapse)."""
    artist = _normalize_name(str(album.get("artist") or ""))
    title = _normalize_name(base_album_title(str(album.get("name") or "")))
    return f"{artist}|{title}"


def song_variant_key(song: dict[str, Any]) -> str:
    artist = _normalize_name(str(song.get("artist") or ""))
    title = _normalize_name(base_album_title(str(song.get("name") or "")))
    if is_single_song(song):
        return f"{artist}|{title}|single"
    release = str(song.get("release_date") or "")[:10]
    return f"{artist}|{title}|{release}"


def _album_pick_score(item: dict[str, Any]) -> tuple[int, str]:
    """Prefer explicit, then latest release date when titles match."""
    return (_variant_preference_rank(item), str(item.get("release_date") or ""))


def _dedupe_variants(
    items: list[dict[str, Any]],
    *,
    key_fn: Callable[[dict[str, Any]], str],
    score_fn: Callable[[dict[str, Any]], tuple] | None = None,
) -> list[dict[str, Any]]:
    if not items:
        return []
    pick_score = score_fn or _variant_preference_rank
    groups: dict[str, list[dict[str, Any]]] = {}
    order: list[str] = []
    for item in items:
        key = key_fn(item)
        if key not in groups:
            groups[key] = []
            order.append(key)
        groups[key].append(item)

    out: list[dict[str, Any]] = []
    for key in order:
        group = groups[key]
        if len(group) == 1:
            out.append(group[0])
            continue
        best = group[0]
        best_score = pick_score(best)
        for item in group[1:]:
            score = pick_score(item)
            if score > best_score:
                best_score = score
                best = item
        out.append(best)
    return out


def dedupe_album_variants(albums: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Prefer explicit over clean; one row per artist + album title."""
    return _dedupe_variants(
        albums, key_fn=album_variant_key, score_fn=_album_pick_score
    )


def dedupe_song_variants(songs: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Prefer explicit over clean; standalone singles group by artist+title."""
    return _dedupe_variants(songs, key_fn=song_variant_key)


# Backwards-compatible aliases
is_explicit_album = is_explicit_item
is_clean_album = is_clean_item
