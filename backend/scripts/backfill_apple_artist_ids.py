"""Backfill apple_music_artist_id on user_artist_preferences from artist names.

Run from backend/: python -m scripts.backfill_apple_artist_ids
"""

from __future__ import annotations

import logging

from dotenv import load_dotenv
from sqlalchemy import select

load_dotenv()

from apple_music_catalog import apple_music_catalog  # noqa: E402
from catalog_resolve import resolve_spotify_artist_id  # noqa: E402
from database import SessionLocal, ensure_schema  # noqa: E402
from models import ArtistCatalogLink, UserArtistPreference  # noqa: E402

logger = logging.getLogger(__name__)


def _looks_like_spotify_id(value: str) -> bool:
    v = (value or "").strip()
    return len(v) == 22 and v.isalnum()


def main() -> int:
    logging.basicConfig(level=logging.INFO, format="%(message)s")
    ensure_schema()
    db = SessionLocal()
    updated = 0
    skipped = 0
    try:
        rows = list(db.scalars(select(UserArtistPreference)).all())
        for row in rows:
            apple_id = (row.apple_music_artist_id or "").strip()
            if apple_id and not _looks_like_spotify_id(apple_id):
                continue
            resolved = apple_music_catalog.search_artist_id(row.artist_name)
            if not resolved:
                logger.warning("No Apple artist for %r", row.artist_name)
                skipped += 1
                continue
            old_apple = row.apple_music_artist_id
            spotify_id = row.spotify_artist_id
            if _looks_like_spotify_id(old_apple) and not spotify_id:
                spotify_id = old_apple
            row.apple_music_artist_id = resolved
            if spotify_id and not row.spotify_artist_id:
                row.spotify_artist_id = spotify_id
            link = db.get(ArtistCatalogLink, resolved)
            if link is None:
                db.add(
                    ArtistCatalogLink(
                        apple_music_artist_id=resolved,
                        spotify_artist_id=spotify_id
                        or resolve_spotify_artist_id(row.artist_name),
                    )
                )
            elif spotify_id and not link.spotify_artist_id:
                link.spotify_artist_id = spotify_id
            updated += 1
        db.commit()
    finally:
        db.close()
    logger.info("Backfill done: updated=%s skipped=%s", updated, skipped)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
