"""Review likes and threaded comments."""

from __future__ import annotations

import uuid
from datetime import datetime, timezone

from fastapi import HTTPException
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from alert_service import create_social_comment_alert, create_social_like_alert
from models import Review, ReviewComment, ReviewLike, User


def _strip_body(text: str) -> str:
    stripped = text.strip()
    if not stripped:
        raise HTTPException(status_code=422, detail="body cannot be empty")
    return stripped


def enrich_reviews(
    db: Session,
    rows: list[tuple[Review, str | None, str | None]],
    *,
    viewer_id: uuid.UUID | None,
) -> list[dict]:
    """Attach like/comment counts and viewer_liked to review rows."""
    if not rows:
        return []
    review_ids = [review.id for review, _, _ in rows]
    like_counts = dict(
        db.execute(
            select(ReviewLike.review_id, func.count())
            .where(ReviewLike.review_id.in_(review_ids))
            .group_by(ReviewLike.review_id)
        ).all()
    )
    comment_counts = dict(
        db.execute(
            select(ReviewComment.review_id, func.count())
            .where(ReviewComment.review_id.in_(review_ids))
            .group_by(ReviewComment.review_id)
        ).all()
    )
    viewer_liked_ids: set[int] = set()
    if viewer_id is not None:
        viewer_liked_ids = set(
            db.scalars(
                select(ReviewLike.review_id).where(
                    ReviewLike.review_id.in_(review_ids),
                    ReviewLike.user_id == viewer_id,
                )
            ).all()
        )
    out: list[dict] = []
    for review, username, avatar_url in rows:
        out.append(
            {
                "review": review,
                "username": username,
                "avatar_url": avatar_url,
                "like_count": int(like_counts.get(review.id, 0)),
                "comment_count": int(comment_counts.get(review.id, 0)),
                "viewer_liked": review.id in viewer_liked_ids,
            }
        )
    return out


def toggle_review_like(db: Session, user_id: uuid.UUID, review_id: int) -> tuple[bool, int]:
    review = db.get(Review, review_id)
    if review is None:
        raise HTTPException(status_code=404, detail="Review not found")
    existing = db.scalar(
        select(ReviewLike).where(
            ReviewLike.review_id == review_id,
            ReviewLike.user_id == user_id,
        )
    )
    actor = db.get(User, user_id)
    if existing is not None:
        db.delete(existing)
        liked = False
    else:
        db.add(ReviewLike(review_id=review_id, user_id=user_id))
        liked = True
    db.commit()
    if liked and actor is not None:
        create_social_like_alert(
            db,
            review_owner_id=review.user_id,
            actor=actor,
            review_id=review_id,
            review_album_title=review.album_title,
            review_score=review.score,
            review_image_url=review.image_url,
        )
    count = db.scalar(
        select(func.count()).select_from(ReviewLike).where(ReviewLike.review_id == review_id)
    )
    return liked, int(count or 0)


def list_review_comments(db: Session, review_id: int, *, viewer_id: uuid.UUID) -> list[dict]:
    review = db.get(Review, review_id)
    if review is None:
        raise HTTPException(status_code=404, detail="Review not found")
    stmt = (
        select(ReviewComment, User.username)
        .join(User, User.id == ReviewComment.user_id)
        .where(ReviewComment.review_id == review_id)
        .order_by(ReviewComment.created_at.asc())
    )
    rows = db.execute(stmt).all()
    return [
        {
            "comment": comment,
            "username": username,
            "is_own": comment.user_id == viewer_id,
        }
        for comment, username in rows
    ]


def create_review_comment(
    db: Session,
    user: User,
    review_id: int,
    *,
    body: str,
    parent_id: int | None,
) -> ReviewComment:
    review = db.get(Review, review_id)
    if review is None:
        raise HTTPException(status_code=404, detail="Review not found")
    text = _strip_body(body)
    if parent_id is not None:
        parent = db.get(ReviewComment, parent_id)
        if parent is None or parent.review_id != review_id:
            raise HTTPException(status_code=404, detail="Parent comment not found")
        if parent.parent_id is not None:
            raise HTTPException(
                status_code=400,
                detail="Replies can only be added to top-level comments",
            )
    row = ReviewComment(
        review_id=review_id,
        user_id=user.id,
        parent_id=parent_id,
        body=text,
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    actor = db.get(User, user.id)
    if actor is not None:
        if review.user_id != user.id:
            create_social_comment_alert(
                db,
                recipient_id=review.user_id,
                actor=actor,
                review_id=review_id,
                comment_id=row.id,
                review_album_title=review.album_title,
                comment_body=text,
                review_image_url=review.image_url,
            )
        if parent_id is not None and parent is not None and parent.user_id != user.id:
            if parent.user_id != review.user_id:
                create_social_comment_alert(
                    db,
                    recipient_id=parent.user_id,
                    actor=actor,
                    review_id=review_id,
                    comment_id=row.id,
                    review_album_title=review.album_title,
                    comment_body=text,
                    review_image_url=review.image_url,
                )
    return row


def update_review_comment(
    db: Session,
    user_id: uuid.UUID,
    comment_id: int,
    *,
    body: str,
) -> ReviewComment:
    row = db.get(ReviewComment, comment_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Comment not found")
    if row.user_id != user_id:
        raise HTTPException(status_code=403, detail="You can only edit your own comments")
    row.body = _strip_body(body)
    row.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(row)
    return row


def delete_review_comment(db: Session, user_id: uuid.UUID, comment_id: int) -> None:
    row = db.get(ReviewComment, comment_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Comment not found")
    if row.user_id != user_id:
        raise HTTPException(status_code=403, detail="You can only delete your own comments")
    db.delete(row)
    db.commit()
