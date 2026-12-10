"""Upcoming album carousel from Apple Music prerelease dates on followed artists."""

from __future__ import annotations

import logging
import os
from datetime import date, datetime, timedelta, timezone
from uuid import UUID

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from alert_service import parse_release_date
import catalog_service
from models import ArtistPollState, CatalogRelease, UserArtistPreference

logger = logging.getLogger(__name__)

UPCOMING_WINDOW_DAYS = int(os.environ.get("UPCOMING_RELEASE_WINDOW_DAYS", "21"))
UPCOMING_SYNC_MAX_ARTISTS = int(os.environ.get("UPCOMING_SYNC_MAX_ARTISTS", "8"))
UPCOMING_SYNC_STALE_HOURS = float(os.environ.get("UPCOMING_SYNC_STALE_HOURS", "6"))
UPCOMING_TRENDING_LIMIT = int(os.environ.get("UPCOMING_TRENDING_LIMIT", "8"))
# Trending (no-follows) looks a bit further ahead so the carousel stays populated.
UPCOMING_TRENDING_WINDOW_DAYS = int(
    os.environ.get("UPCOMING_TRENDING_WINDOW_DAYS", "45")
)
# Popular artists used to seed "DROPPING SOON" when the viewer follows nobody.
# Format: apple_music_artist_id, display name.
TRENDING_SEED_ARTISTS: list[tuple[str, str]] = [
    ("24375409", "Hot Chip"),
    ("1462541757", "Teddy Swims"),
    ("466044182", "Kacey Musgraves"),
    ("566867492", "CHVRCHES"),
    ("1424342162", "Slayyyter"),
    ("2989748", "Mogwai"),
    ("318147460", "Keaton Henson"),
    ("2556490", "Atmosphere"),
    ("1237012992", "Don Toliver"),
    ("435300447", "2 Chainz"),
    ("406148755", "Bicep"),
    ("784665014", "Charlotte Cardin"),
    ("829841579", "Tessa Violet"),
    ("966309175", "Post Malone"),
    ("412778295", "Ariana Grande"),
    ("1065981054", "Billie Eilish"),
    ("390647681", "Sabrina Carpenter"),
    ("1264818718", "Chappell Roan"),
]


def _today() -> date:
    return datetime.now(timezone.utc).date()


def _artwork_url(album: dict) -> str | None:
    raw = album.get("artwork_url") or album.get("image_url")
    return str(raw).strip() if raw else None


def _apple_music_url(album: dict) -> str | None:
    raw = album.get("apple_music_url") or album.get("url")
    return str(raw).strip() if raw else None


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
    title = (album.get("name") or "").strip()
    artwork = _artwork_url(album)
    apple_url = _apple_music_url(album)
    album_type = album.get("album_type") or "album"

    if existing:
        if release_date is not None:
            existing.release_date = release_date
        if title:
            existing.release_title = title
        if artwork:
            existing.artwork_url = artwork
        if apple_url and not existing.apple_music_url:
            existing.apple_music_url = apple_url
        if album.get("upc") and not existing.upc:
            existing.upc = album["upc"]
        if album_type:
            existing.album_type = album_type
        return existing

    row = CatalogRelease(
        apple_music_album_id=aid,
        apple_music_artist_id=apple_artist_id,
        artist_name=artist_name,
        release_title=title or "Untitled",
        release_date=release_date,
        album_type=album_type,
        artwork_url=artwork,
        upc=album.get("upc"),
        apple_music_url=apple_url,
        first_seen_at=first_seen,
    )
    db.add(row)
    db.flush()
    return row


def followed_artists(db: Session, user_id: UUID) -> list[tuple[str, str]]:
    """Return (apple_music_artist_id, artist_name) for release-alert follows."""
    rows = db.execute(
        select(
            UserArtistPreference.apple_music_artist_id,
            UserArtistPreference.artist_name,
        ).where(
            UserArtistPreference.user_id == user_id,
            UserArtistPreference.notify_on_release.is_(True),
        )
    ).all()
    return [(r[0], r[1]) for r in rows if r[0]]


def _followed_artists(db: Session, user_id: UUID) -> list[tuple[str, str]]:
    return followed_artists(db, user_id)


def _artist_is_stale(db: Session, apple_artist_id: str, *, now: datetime) -> bool:
    state = db.get(ArtistPollState, apple_artist_id)
    if state is None or state.last_polled_at is None:
        return True
    age = now - state.last_polled_at
    return age >= timedelta(hours=UPCOMING_SYNC_STALE_HOURS)


def _touch_poll_state(db: Session, apple_artist_id: str, *, now: datetime) -> None:
    state = db.get(ArtistPollState, apple_artist_id)
    if state is None:
        state = ArtistPollState(
            apple_music_artist_id=apple_artist_id,
            last_polled_at=now,
            consecutive_failures=0,
        )
        db.add(state)
        return
    state.last_polled_at = now
    state.consecutive_failures = 0


def sync_followed_artist_catalog(
    db: Session,
    *,
    apple_artist_id: str,
    artist_name: str,
) -> None:
    """Pull Apple discography and upsert into catalog_releases (including future dates)."""
    now = datetime.now(timezone.utc)
    try:
        discography = catalog_service.list_artist_albums(apple_artist_id)
    except Exception as exc:
        logger.warning("Upcoming sync failed for %s: %s", apple_artist_id, exc)
        state = db.get(ArtistPollState, apple_artist_id)
        if state is None:
            state = ArtistPollState(apple_music_artist_id=apple_artist_id)
            db.add(state)
        state.consecutive_failures = int(state.consecutive_failures or 0) + 1
        state.last_polled_at = now
        return

    for album in discography:
        aid = album.get("apple_music_album_id")
        if not aid:
            continue
        _upsert_catalog_release(
            db,
            album,
            apple_artist_id=apple_artist_id,
            artist_name=artist_name,
            first_seen=now,
        )
    _touch_poll_state(db, apple_artist_id, now=now)


def sync_stale_followed_artists(db: Session, user_id: UUID) -> int:
    """Refresh a capped set of stale followed artists. Returns artists synced."""
    followed = _followed_artists(db, user_id)
    if not followed:
        return 0

    now = datetime.now(timezone.utc)
    stale = [
        (aid, name)
        for aid, name in followed
        if _artist_is_stale(db, aid, now=now)
    ]
    # Prefer never-polled artists first.
    stale.sort(
        key=lambda pair: (
            0
            if (db.get(ArtistPollState, pair[0]) is None
                or db.get(ArtistPollState, pair[0]).last_polled_at is None)
            else 1,
            pair[1].lower(),
        )
    )
    synced = 0
    for apple_artist_id, artist_name in stale[:UPCOMING_SYNC_MAX_ARTISTS]:
        sync_followed_artist_catalog(
            db,
            apple_artist_id=apple_artist_id,
            artist_name=artist_name,
        )
        synced += 1
    if synced:
        db.commit()
    return synced


def _follower_counts(db: Session, artist_ids: list[str]) -> dict[str, int]:
    if not artist_ids:
        return {}
    rows = db.execute(
        select(
            UserArtistPreference.apple_music_artist_id,
            func.count(),
        )
        .where(
            UserArtistPreference.apple_music_artist_id.in_(artist_ids),
            UserArtistPreference.notify_on_release.is_(True),
        )
        .group_by(UserArtistPreference.apple_music_artist_id)
    ).all()
    return {str(r[0]): int(r[1]) for r in rows}


def _status_and_countdown(release_date: date | None) -> tuple[str, str]:
    today = _today()
    if release_date is None:
        return ("Upcoming", "—")
    if release_date <= today:
        return ("Out now", "OUT NOW")
    delta = (release_date - today).days
    if delta == 1:
        return ("Tomorrow", "1D")
    return ("Upcoming", f"{delta}D")


def catalog_release_to_api_dict(row: CatalogRelease, *, hype_count: int) -> dict:
    status, countdown = _status_and_countdown(row.release_date)
    artwork = (row.artwork_url or "").strip()
    return {
        "title": row.release_title,
        "artist": row.artist_name,
        "artwork_url": artwork,
        "hype_count": hype_count,
        "release_date": row.release_date.isoformat() if row.release_date else None,
        "status": status,
        "countdown": countdown,
        "apple_music_album_id": row.apple_music_album_id,
        "apple_music_url": row.apple_music_url,
        "spotify_album_id": row.spotify_album_id,
        "spotify_url": row.spotify_url,
    }


def _query_upcoming_rows(
    db: Session,
    *,
    artist_ids: list[str] | None,
    window_days: int,
    limit: int,
) -> list[CatalogRelease]:
    today = _today()
    end = today + timedelta(days=window_days)
    stmt = select(CatalogRelease).where(
        CatalogRelease.release_date.is_not(None),
        CatalogRelease.release_date >= today,
        CatalogRelease.release_date <= end,
        CatalogRelease.album_type == "album",
    )
    if artist_ids is not None:
        if not artist_ids:
            return []
        stmt = stmt.where(CatalogRelease.apple_music_artist_id.in_(artist_ids))
    return list(
        db.scalars(
            stmt.order_by(
                CatalogRelease.release_date.asc(),
                CatalogRelease.release_title.asc(),
            ).limit(max(limit * 3, limit))
        ).all()
    )


def _rows_to_api(
    db: Session,
    rows: list[CatalogRelease],
    *,
    limit: int,
) -> list[dict]:
    artist_ids = list({r.apple_music_artist_id for r in rows if r.apple_music_artist_id})
    counts = _follower_counts(db, artist_ids)
    # Prefer sooner drops, break ties with follower "hype".
    ranked = sorted(
        rows,
        key=lambda r: (
            r.release_date or date.max,
            -counts.get(r.apple_music_artist_id, 0),
            r.release_title.lower(),
        ),
    )
    out: list[dict] = []
    for row in ranked:
        artwork = (row.artwork_url or "").strip()
        if not artwork:
            continue
        out.append(
            catalog_release_to_api_dict(
                row,
                hype_count=counts.get(row.apple_music_artist_id, 0),
            )
        )
        if len(out) >= limit:
            break
    return out


def sync_trending_seed_artists(db: Session) -> int:
    """Refresh stale seed artists used for the no-follows carousel."""
    now = datetime.now(timezone.utc)
    stale = [
        (aid, name)
        for aid, name in TRENDING_SEED_ARTISTS
        if _artist_is_stale(db, aid, now=now)
    ]
    synced = 0
    for apple_artist_id, artist_name in stale[: max(UPCOMING_SYNC_MAX_ARTISTS, 12)]:
        sync_followed_artist_catalog(
            db,
            apple_artist_id=apple_artist_id,
            artist_name=artist_name,
        )
        synced += 1
    if synced:
        db.commit()
    return synced


def list_trending_upcoming(
    db: Session,
    *,
    window_days: int | None = None,
    limit: int | None = None,
    sync: bool = True,
) -> list[dict]:
    """Top upcoming full albums across seed/popular artists (no personal follows)."""
    window = (
        UPCOMING_TRENDING_WINDOW_DAYS
        if window_days is None
        else max(0, int(window_days))
    )
    cap = UPCOMING_TRENDING_LIMIT if limit is None else max(1, min(int(limit), 15))

    if sync:
        sync_trending_seed_artists(db)

    seed_ids = [aid for aid, _ in TRENDING_SEED_ARTISTS]
    # Prefer seed artists, but also include any other upcoming already in catalog.
    rows = _query_upcoming_rows(
        db, artist_ids=None, window_days=window, limit=cap
    )
    if not rows and seed_ids:
        rows = _query_upcoming_rows(
            db, artist_ids=seed_ids, window_days=window, limit=cap
        )
    return _rows_to_api(db, rows, limit=cap)


def list_upcoming_for_user(
    db: Session,
    user_id: UUID,
    *,
    window_days: int | None = None,
    sync: bool = True,
) -> list[dict]:
    """Upcoming full albums for artists the user follows (Apple prerelease dates)."""
    window = UPCOMING_WINDOW_DAYS if window_days is None else max(0, int(window_days))
    followed = _followed_artists(db, user_id)
    if not followed:
        return []

    if sync:
        sync_stale_followed_artists(db, user_id)

    artist_ids = [aid for aid, _ in followed]
    rows = _query_upcoming_rows(
        db, artist_ids=artist_ids, window_days=window, limit=30
    )
    return _rows_to_api(db, rows, limit=30)
