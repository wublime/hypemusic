"""Poll Spotify/Apple catalog for new releases and fan out in-app alerts.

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
from apple_music_catalog import AppleMusicCatalog, _normalize_name  # noqa: E402
from database import SessionLocal, ensure_schema  # noqa: E402
from models import (  # noqa: E402
    ArtistCatalogLink,
    ArtistPollState,
    CatalogRelease,
    UserArtistPreference,
)
from spotify_service import spotify_service  # noqa: E402

logger = logging.getLogger(__name__)

RELEASE_WINDOW_DAYS = int(os.environ.get("RELEASE_WINDOW_DAYS", "14"))
RELEASE_POLL_MAX_ARTISTS = int(os.environ.get("RELEASE_POLL_MAX_ARTISTS", "200"))
RELEASE_POLL_ARTIST_DELAY_SEC = float(
    os.environ.get("RELEASE_POLL_ARTIST_DELAY_SEC", "2.5")
)


def _enabled() -> bool:
    return os.environ.get("RELEASE_POLL_ENABLED", "1").strip().lower() not in (
        "0",
        "false",
        "no",
    )


def _today() -> date:
    return datetime.now(timezone.utc).date()


def _parse_release_date(value: str) -> date | None:
    return parse_release_date(value)


def _is_alertable_release(release_date: date | None, *, window_days: int) -> bool:
    today = _today()
    if release_date is None:
        return False
    if release_date > today:
        return False
    cutoff = today - timedelta(days=window_days)
    return release_date >= cutoff


def _artists_to_poll(db: Session) -> list[tuple[str, str]]:
    """Distinct (spotify_artist_id, artist_name) with notify_on_release subscribers."""
    rows = db.execute(
        select(
            UserArtistPreference.spotify_artist_id,
            func.min(UserArtistPreference.artist_name),
        )
        .where(UserArtistPreference.notify_on_release.is_(True))
        .group_by(UserArtistPreference.spotify_artist_id)
    ).all()
    artists = [(r[0], r[1]) for r in rows if r[0]]
    if len(artists) <= RELEASE_POLL_MAX_ARTISTS:
        return artists

    states = {
        s.spotify_artist_id: s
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


def _get_or_create_poll_state(db: Session, spotify_artist_id: str) -> ArtistPollState:
    row = db.get(ArtistPollState, spotify_artist_id)
    if row is None:
        row = ArtistPollState(spotify_artist_id=spotify_artist_id)
        db.add(row)
        db.flush()
    return row


def _subscribers(
    db: Session, spotify_artist_id: str
) -> tuple[list, dict]:
    rows = db.scalars(
        select(UserArtistPreference).where(
            UserArtistPreference.spotify_artist_id == spotify_artist_id,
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
    artist_name: str,
    first_seen: datetime,
    apple_album_id: str | None = None,
    apple_url: str | None = None,
) -> CatalogRelease:
    aid = album["spotify_album_id"]
    existing = db.get(CatalogRelease, aid)
    release_date = _parse_release_date(album.get("release_date", ""))
    if existing:
        if apple_album_id and not existing.apple_music_album_id:
            existing.apple_music_album_id = apple_album_id
        if apple_url and not existing.apple_music_url:
            existing.apple_music_url = apple_url
        return existing
    row = CatalogRelease(
        spotify_album_id=aid,
        spotify_artist_id=album["spotify_artist_id"],
        artist_name=artist_name,
        release_title=album.get("name", ""),
        release_date=release_date,
        album_type=album.get("album_type", "album"),
        artwork_url=album.get("image_url"),
        apple_music_album_id=apple_album_id,
        spotify_url=album.get("spotify_url"),
        apple_music_url=apple_url,
        first_seen_at=first_seen,
    )
    db.add(row)
    db.flush()
    return row


def _match_apple_album(
    apple_albums: list[dict], album: dict
) -> tuple[str | None, str | None]:
    title_norm = _normalize_name(album.get("name", ""))
    release = _parse_release_date(album.get("release_date", ""))
    for item in apple_albums:
        if _normalize_name(item.get("name", "")) != title_norm:
            continue
        apple_date = _parse_release_date(item.get("release_date", ""))
        if release and apple_date and release != apple_date:
            continue
        aid = item.get("apple_music_album_id")
        url = item.get("url")
        if aid:
            if not url:
                sf = os.environ.get("APPLE_MUSIC_STOREFRONT", "us")
                url = f"https://music.apple.com/{sf}/album/id{aid}"
            return aid, url
    return None, None


def _resolve_apple_link(
    db: Session,
    spotify_artist_id: str,
    artist_name: str,
    apple: AppleMusicCatalog,
) -> str | None:
    link = db.get(ArtistCatalogLink, spotify_artist_id)
    if link:
        return link.apple_music_artist_id
    apple_id = apple.search_artist_id(artist_name)
    if not apple_id:
        return None
    db.add(
        ArtistCatalogLink(
            spotify_artist_id=spotify_artist_id,
            apple_music_artist_id=apple_id,
        )
    )
    db.commit()
    return apple_id


def poll_artist(
    db: Session,
    spotify,
    apple: AppleMusicCatalog,
    spotify_artist_id: str,
    artist_name: str,
) -> tuple[int, int, bool]:
    """Returns (new_releases, alerts_created, spotify_failed)."""
    state = _get_or_create_poll_state(db, spotify_artist_id)
    now = datetime.now(timezone.utc)

    is_baseline = state.baseline_completed_at is None
    min_release_date = None
    if not is_baseline:
        min_release_date = _today() - timedelta(days=RELEASE_WINDOW_DAYS)

    try:
        discography = spotify.get_artist_discography(
            spotify_artist_id,
            min_release_date=min_release_date,
        )
    except Exception as exc:
        logger.warning("Spotify discography failed for %s: %s", spotify_artist_id, exc)
        state.consecutive_failures += 1
        state.last_polled_at = now
        db.commit()
        return 0, 0, True

    apple_albums: list[dict] = []
    try:
        apple_artist_id = _resolve_apple_link(db, spotify_artist_id, artist_name, apple)
        if apple_artist_id:
            apple_albums = apple.list_artist_albums(apple_artist_id)
    except Exception as exc:
        logger.warning("Apple catalog failed for %s: %s", spotify_artist_id, exc)

    known_ids = set(
        db.scalars(
            select(CatalogRelease.spotify_album_id).where(
                CatalogRelease.spotify_artist_id == spotify_artist_id
            )
        ).all()
    )

    new_releases = 0
    alerts_created = 0
    subscriber_ids, baselines = _subscribers(db, spotify_artist_id)

    for album in discography:
        aid = album.get("spotify_album_id") or album.get("spotify_id")
        if not aid:
            continue
        album["spotify_album_id"] = aid
        release_date = _parse_release_date(album.get("release_date", ""))
        apple_id, apple_url = _match_apple_album(apple_albums, album)
        if apple_id and not apple_url:
            sf = os.environ.get("APPLE_MUSIC_STOREFRONT", "us")
            apple_url = f"https://music.apple.com/{sf}/album/id{apple_id}"

        was_known = aid in known_ids
        catalog_row = _upsert_catalog_release(
            db,
            album,
            artist_name=artist_name,
            first_seen=now,
            apple_album_id=apple_id,
            apple_url=apple_url,
        )
        known_ids.add(aid)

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
        )

    if is_baseline:
        state.baseline_completed_at = now
        db.commit()
    else:
        db.commit()

    state.consecutive_failures = 0
    state.last_polled_at = now
    db.commit()
    return new_releases, alerts_created, False


def run_poll() -> dict[str, int]:
    ensure_schema()
    db = SessionLocal()
    spotify = spotify_service
    apple = AppleMusicCatalog()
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
        for index, (spotify_artist_id, artist_name) in enumerate(artists):
            if index > 0 and RELEASE_POLL_ARTIST_DELAY_SEC > 0:
                time.sleep(RELEASE_POLL_ARTIST_DELAY_SEC)
            try:
                new_r, new_a, spotify_failed = poll_artist(
                    db, spotify, apple, spotify_artist_id, artist_name
                )
                if spotify_failed:
                    stats["errors"] += 1
                else:
                    stats["artists_polled"] += 1
                stats["new_releases"] += new_r
                stats["alerts_created"] += new_a
            except Exception as exc:
                stats["errors"] += 1
                logger.exception("Poll failed for %s: %s", spotify_artist_id, exc)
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
