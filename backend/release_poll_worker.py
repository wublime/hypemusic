"""Poll Apple Music catalog for new releases and fan out in-app alerts.

Run: python -m release_poll_worker
Cron: */30 * * * * (every 30 minutes)
"""

from __future__ import annotations

import logging
import os
import sys
import time
from datetime import date, datetime, timedelta, timezone

from dotenv import load_dotenv
from sqlalchemy import func, select
from sqlalchemy.orm import Session

load_dotenv()

from alert_service import fan_out_release_alerts, parse_release_date  # noqa: E402
from apple_music import mint_developer_token  # noqa: E402
import catalog_service  # noqa: E402
from catalog_resolve import enrich_catalog_release_spotify  # noqa: E402
from database import SessionLocal, ensure_schema  # noqa: E402
from models import ArtistPollState, CatalogRelease, UserArtistPreference  # noqa: E402

logger = logging.getLogger(__name__)

RELEASE_WINDOW_DAYS = int(os.environ.get("RELEASE_WINDOW_DAYS", "14"))
RELEASE_POLL_MAX_ARTISTS = int(os.environ.get("RELEASE_POLL_MAX_ARTISTS", "200"))
RELEASE_POLL_ARTIST_DELAY_SEC = float(
    os.environ.get("RELEASE_POLL_ARTIST_DELAY_SEC", "2.5")
)


def _poll_source() -> str:
    return (os.environ.get("RELEASE_POLL_SOURCE") or "apple").strip().lower()


def _enabled() -> bool:
    return os.environ.get("RELEASE_POLL_ENABLED", "1").strip().lower() not in (
        "0",
        "false",
        "no",
    )


def _apple_music_configured() -> bool:
    team = (os.environ.get("APPLE_MUSIC_TEAM_ID") or "").strip()
    key_id = (os.environ.get("APPLE_MUSIC_KEY_ID") or "").strip()
    key_path = (os.environ.get("APPLE_MUSIC_PRIVATE_KEY_PATH") or "").strip()
    return bool(team and key_id and key_path)


def _album_artwork_url(album: dict) -> str | None:
    raw = album.get("artwork_url") or album.get("image_url")
    return str(raw).strip() if raw else None


def _album_apple_music_url(album: dict) -> str | None:
    raw = album.get("apple_music_url") or album.get("url")
    return str(raw).strip() if raw else None


def _today() -> date:
    return datetime.now(timezone.utc).date()


def _is_alertable_release(release_date: date | None, *, window_days: int) -> bool:
    today = _today()
    if release_date is None:
        return False
    if release_date > today:
        return False
    cutoff = today - timedelta(days=window_days)
    return release_date >= cutoff


def _artists_to_poll(db: Session) -> list[tuple[str, str]]:
    """Distinct (apple_music_artist_id, artist_name) with notify_on_release subscribers."""
    rows = db.execute(
        select(
            UserArtistPreference.apple_music_artist_id,
            func.min(UserArtistPreference.artist_name),
        )
        .where(UserArtistPreference.notify_on_release.is_(True))
        .group_by(UserArtistPreference.apple_music_artist_id)
    ).all()
    artists = [(r[0], r[1]) for r in rows if r[0]]
    if len(artists) <= RELEASE_POLL_MAX_ARTISTS:
        return artists

    states = {
        s.apple_music_artist_id: s
        for s in db.scalars(select(ArtistPollState)).all()
    }
    artists.sort(
        key=lambda pair: (
            states.get(pair[0]).last_polled_at
            if states.get(pair[0]) and states.get(pair[0]).last_polled_at
            else datetime.min.replace(tzinfo=timezone.utc)
        )
    )
    return artists[:RELEASE_POLL_MAX_ARTISTS]


def _get_or_create_poll_state(db: Session, apple_artist_id: str) -> ArtistPollState:
    row = db.get(ArtistPollState, apple_artist_id)
    if row is None:
        row = ArtistPollState(apple_music_artist_id=apple_artist_id)
        db.add(row)
        db.flush()
    return row


def _subscribers(
    db: Session, apple_artist_id: str
) -> tuple[list, dict]:
    rows = db.scalars(
        select(UserArtistPreference).where(
            UserArtistPreference.apple_music_artist_id == apple_artist_id,
            UserArtistPreference.notify_on_release.is_(True),
        )
    ).all()
    user_ids = [r.user_id for r in rows]
    baselines = {r.user_id: r.release_alert_baseline_at for r in rows}
    return user_ids, baselines


def _upsert_catalog_release(
    db: Session,
    album: dict,
    *,
    apple_artist_id: str,
    artist_name: str,
    first_seen: datetime,
) -> CatalogRelease:
    aid = album["apple_music_album_id"]
    existing = db.get(CatalogRelease, aid)
    release_date = parse_release_date(album.get("release_date", ""))
    if existing:
        if album.get("upc") and not existing.upc:
            existing.upc = album["upc"]
        apple_url = _album_apple_music_url(album)
        if apple_url and not existing.apple_music_url:
            existing.apple_music_url = apple_url
        artwork = _album_artwork_url(album)
        if artwork and not existing.artwork_url:
            existing.artwork_url = artwork
        return existing
    row = CatalogRelease(
        apple_music_album_id=aid,
        apple_music_artist_id=apple_artist_id,
        artist_name=artist_name,
        release_title=album.get("name", ""),
        release_date=release_date,
        album_type=album.get("album_type", "album"),
        artwork_url=_album_artwork_url(album),
        upc=album.get("upc"),
        apple_music_url=_album_apple_music_url(album),
        first_seen_at=first_seen,
    )
    db.add(row)
    db.flush()
    return row


def poll_artist(
    db: Session,
    apple_artist_id: str,
    artist_name: str,
) -> tuple[int, int, bool]:
    """Returns (new_releases, alerts_created, failed)."""
    state = _get_or_create_poll_state(db, apple_artist_id)
    now = datetime.now(timezone.utc)
    is_baseline = state.baseline_completed_at is None

    try:
        # Same filtering/dedupe as artist page and album search (full albums only).
        discography = catalog_service.list_artist_albums(apple_artist_id)
    except Exception as exc:
        logger.warning("Apple discography failed for %s: %s", apple_artist_id, exc)
        state.consecutive_failures += 1
        state.last_polled_at = now
        db.commit()
        return 0, 0, True

    known_ids = set(
        db.scalars(
            select(CatalogRelease.apple_music_album_id).where(
                CatalogRelease.apple_music_artist_id == apple_artist_id
            )
        ).all()
    )

    new_releases = 0
    alerts_created = 0
    subscriber_ids, baselines = _subscribers(db, apple_artist_id)

    for album in discography:
        aid = album.get("apple_music_album_id")
        if not aid:
            continue

        release_date = parse_release_date(album.get("release_date", ""))
        was_known = aid in known_ids
        catalog_row = _upsert_catalog_release(
            db,
            album,
            apple_artist_id=apple_artist_id,
            artist_name=artist_name,
            first_seen=now,
        )
        known_ids.add(aid)

        try:
            enrich_catalog_release_spotify(catalog_row)
        except Exception as exc:
            logger.debug("Spotify enrichment skipped for %s: %s", aid, exc)

        if is_baseline:
            continue

        if was_known:
            continue

        if not _is_alertable_release(release_date, window_days=RELEASE_WINDOW_DAYS):
            continue

        new_releases += 1
        alerts_created += fan_out_release_alerts(
            db,
            catalog_row,
            subscriber_user_ids=subscriber_ids,
            baseline_by_user=baselines,
            window_days=RELEASE_WINDOW_DAYS,
        )

    if is_baseline:
        state.baseline_completed_at = now

    state.consecutive_failures = 0
    state.last_polled_at = now
    db.commit()
    return new_releases, alerts_created, False


def run_poll() -> dict[str, int]:
    ensure_schema()
    if _poll_source() != "apple":
        logger.error("RELEASE_POLL_SOURCE=%s is not supported; use apple", _poll_source())
        return {"artists_polled": 0, "new_releases": 0, "alerts_created": 0, "errors": 1}
    if not _apple_music_configured():
        logger.error(
            "APPLE_MUSIC_TEAM_ID, APPLE_MUSIC_KEY_ID, and APPLE_MUSIC_PRIVATE_KEY_PATH "
            "must be set"
        )
        return {"artists_polled": 0, "new_releases": 0, "alerts_created": 0, "errors": 1}
    try:
        mint_developer_token()
    except Exception as exc:
        logger.error("Apple Music developer token failed: %s", exc)
        return {"artists_polled": 0, "new_releases": 0, "alerts_created": 0, "errors": 1}

    db = SessionLocal()
    stats = {
        "artists_polled": 0,
        "new_releases": 0,
        "alerts_created": 0,
        "errors": 0,
    }
    try:
        artists = _artists_to_poll(db)
        if not artists:
            logger.info("No artists to poll")
            return stats
        for index, (apple_artist_id, artist_name) in enumerate(artists):
            if index > 0 and RELEASE_POLL_ARTIST_DELAY_SEC > 0:
                time.sleep(RELEASE_POLL_ARTIST_DELAY_SEC)
            try:
                new_r, new_a, failed = poll_artist(
                    db, apple_artist_id, artist_name
                )
                if failed:
                    stats["errors"] += 1
                else:
                    stats["artists_polled"] += 1
                stats["new_releases"] += new_r
                stats["alerts_created"] += new_a
            except Exception as exc:
                stats["errors"] += 1
                logger.exception("Poll failed for %s: %s", apple_artist_id, exc)
                db.rollback()
    finally:
        db.close()
    return stats


def main() -> int:
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s %(levelname)s %(message)s",
    )
    if not _enabled():
        logger.info("RELEASE_POLL_ENABLED is off; exiting")
        return 0
    stats = run_poll()
    logger.info(
        "Poll complete: artists=%s new_releases=%s alerts=%s errors=%s",
        stats["artists_polled"],
        stats["new_releases"],
        stats["alerts_created"],
        stats["errors"],
    )
    return 0 if stats["errors"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
