"""In-app alerts: list, mark read, and fan-out helpers."""

from __future__ import annotations

import uuid
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import select
from sqlalchemy.orm import Session

from models import Alert, CatalogRelease


def list_alerts(
    db: Session,
    user_id: uuid.UUID,
    *,
    types: list[str] | None = None,
    unread_only: bool = False,
    limit: int = 50,
    before: datetime | None = None,
) -> list[Alert]:
    limit = max(1, min(int(limit), 100))
    stmt = select(Alert).where(Alert.user_id == user_id)
    if types:
        stmt = stmt.where(Alert.type.in_(types))
    if unread_only:
        stmt = stmt.where(Alert.read_at.is_(None))
    if before is not None:
        stmt = stmt.where(Alert.created_at < before)
    stmt = stmt.order_by(Alert.created_at.desc(), Alert.id.desc()).limit(limit)
    return list(db.scalars(stmt).all())


def mark_alert_read(db: Session, user_id: uuid.UUID, alert_id: uuid.UUID) -> Alert | None:
    row = db.get(Alert, alert_id)
    if row is None or row.user_id != user_id:
        return None
    if row.read_at is None:
        row.read_at = datetime.now(timezone.utc)
        db.commit()
        db.refresh(row)
    return row


def mark_all_alerts_read(
    db: Session,
    user_id: uuid.UUID,
    *,
    alert_type: str | None = None,
) -> int:
    now = datetime.now(timezone.utc)
    stmt = select(Alert).where(
        Alert.user_id == user_id,
        Alert.read_at.is_(None),
    )
    if alert_type:
        stmt = stmt.where(Alert.type == alert_type)
    rows = list(db.scalars(stmt).all())
    for row in rows:
        row.read_at = now
    db.commit()
    return len(rows)


def _passes_release_baseline(
    *,
    release_date: date | None,
    baseline: datetime,
    window_days: int,
) -> bool:
    """Alert only if release is in window and on/after user subscription date."""
    if release_date is None:
        return False
    today = datetime.now(timezone.utc).date()
    if release_date > today:
        return False
    cutoff = today - timedelta(days=window_days)
    if release_date < cutoff:
        return False
    return release_date >= baseline.date()


def fan_out_release_alerts(
    db: Session,
    catalog: CatalogRelease,
    *,
    subscriber_user_ids: list[uuid.UUID],
    baseline_by_user: dict[uuid.UUID, datetime],
    window_days: int = 14,
) -> int:
    """Create artist_release alerts for subscribers passing cutoff rules."""
    created = 0
    album_type_label = "single" if catalog.album_type == "single" else "album"
    title = f"New {album_type_label}"
    body = f"{catalog.artist_name} — {catalog.release_title}"
    apple_album_id = catalog.apple_music_album_id
    for user_id in subscriber_user_ids:
        baseline = baseline_by_user.get(user_id)
        if baseline is not None:
            if not _passes_release_baseline(
                release_date=catalog.release_date,
                baseline=baseline,
                window_days=window_days,
            ):
                continue
        existing = db.scalar(
            select(Alert).where(
                Alert.user_id == user_id,
                Alert.type == "artist_release",
                Alert.apple_music_album_id == apple_album_id,
            )
        )
        if existing is not None:
            continue
        db.add(
            Alert(
                user_id=user_id,
                type="artist_release",
                title=title,
                body=body,
                artwork_url=catalog.artwork_url,
                apple_music_artist_id=catalog.apple_music_artist_id,
                apple_music_album_id=apple_album_id,
                release_date=catalog.release_date,
                spotify_artist_id=catalog.spotify_artist_id,
                spotify_album_id=catalog.spotify_album_id,
                spotify_url=catalog.spotify_url,
                apple_music_url=catalog.apple_music_url,
            )
        )
        created += 1
    if created:
        db.commit()
    return created


def create_social_like_alert(
    db: Session,
    *,
    review_owner_id: uuid.UUID,
    actor,
    review_id: int,
    review_album_title: str,
    review_score: float,
    review_image_url: str | None,
) -> None:
    from models import User

    if not isinstance(actor, User):
        raise TypeError("actor must be User")
    if actor.id == review_owner_id:
        return
    existing = db.scalar(
        select(Alert).where(
            Alert.user_id == review_owner_id,
            Alert.type == "social_like",
            Alert.review_id == review_id,
            Alert.actor_user_id == actor.id,
            Alert.read_at.is_(None),
        )
    )
    if existing is not None:
        return
    handle = f"@{actor.username}" if actor.username else "@user"
    db.add(
        Alert(
            user_id=review_owner_id,
            type="social_like",
            title=f"{handle} liked your review",
            body=f"{review_album_title} — {review_score:g}",
            artwork_url=review_image_url,
            actor_user_id=actor.id,
            actor_username=actor.username,
            actor_avatar_url=actor.avatar_url,
            review_id=review_id,
        )
    )
    db.commit()


def create_social_comment_alert(
    db: Session,
    *,
    recipient_id: uuid.UUID,
    actor,
    review_id: int,
    comment_id: int,
    review_album_title: str,
    comment_body: str,
    review_image_url: str | None,
) -> None:
    from models import User

    if not isinstance(actor, User):
        raise TypeError("actor must be User")
    if actor.id == recipient_id:
        return
    handle = f"@{actor.username}" if actor.username else "@user"
    preview = comment_body.strip()
    if len(preview) > 120:
        preview = preview[:117] + "..."
    db.add(
        Alert(
            user_id=recipient_id,
            type="social_comment",
            title=f"{handle} commented on your review",
            body=preview or review_album_title,
            artwork_url=review_image_url,
            actor_user_id=actor.id,
            actor_username=actor.username,
            actor_avatar_url=actor.avatar_url,
            review_id=review_id,
            comment_id=comment_id,
        )
    )
    db.commit()


def parse_release_date(value: str) -> Optional[date]:
    raw = (value or "").strip()
    if not raw:
        return None
    part = raw[:10]
    try:
        return date.fromisoformat(part)
    except ValueError:
        return None
