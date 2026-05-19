"""Friend requests and accepted friendships."""

from __future__ import annotations

import uuid
from datetime import datetime, timezone
from typing import Literal, Optional

from fastapi import HTTPException
from sqlalchemy import and_, or_, select
from sqlalchemy.orm import Session

from models import Friendship, User

FriendshipStatus = Literal["none", "pending_outgoing", "pending_incoming", "friends"]


def _normalize_username(value: str) -> str:
    return value.lower().strip().lstrip("@")


def find_friendship(db: Session, user_a: uuid.UUID, user_b: uuid.UUID) -> Optional[Friendship]:
    return db.scalar(
        select(Friendship).where(
            or_(
                and_(Friendship.requester_id == user_a, Friendship.addressee_id == user_b),
                and_(Friendship.requester_id == user_b, Friendship.addressee_id == user_a),
            )
        )
    )


def friendship_status_for(
    db: Session, viewer_id: uuid.UUID, other_id: uuid.UUID
) -> FriendshipStatus:
    if viewer_id == other_id:
        return "none"
    row = find_friendship(db, viewer_id, other_id)
    if row is None or row.status == "declined":
        return "none"
    if row.status == "accepted":
        return "friends"
    if row.status == "pending":
        if row.requester_id == viewer_id:
            return "pending_outgoing"
        return "pending_incoming"
    return "none"


def search_users(db: Session, viewer: User, query: str, *, limit: int = 20) -> list[User]:
    q = _normalize_username(query)
    if len(q) < 2:
        return []
    pattern = f"{q}%"
    stmt = (
        select(User)
        .where(
            User.id != viewer.id,
            User.onboarding_complete.is_(True),
            User.username.is_not(None),
            User.username.ilike(pattern),
        )
        .order_by(User.username)
        .limit(limit)
    )
    return list(db.scalars(stmt).all())


def send_friend_request(db: Session, requester: User, username: str) -> Friendship:
    normalized = _normalize_username(username)
    addressee = db.scalar(
        select(User).where(
            User.username == normalized,
            User.onboarding_complete.is_(True),
        )
    )
    if addressee is None:
        raise HTTPException(status_code=404, detail="User not found")
    if addressee.id == requester.id:
        raise HTTPException(status_code=400, detail="You cannot add yourself")

    existing = find_friendship(db, requester.id, addressee.id)
    if existing is not None:
        if existing.status == "accepted":
            raise HTTPException(status_code=409, detail="Already friends")
        if existing.status == "pending":
            if existing.requester_id == requester.id:
                raise HTTPException(status_code=409, detail="Friend request already sent")
            # Other user already sent us a request — accept it.
            existing.status = "accepted"
            existing.updated_at = datetime.now(timezone.utc)
            db.commit()
            db.refresh(existing)
            return existing
        if existing.status == "declined":
            existing.status = "pending"
            existing.requester_id = requester.id
            existing.addressee_id = addressee.id
            existing.updated_at = datetime.now(timezone.utc)
            db.commit()
            db.refresh(existing)
            return existing

    row = Friendship(
        requester_id=requester.id,
        addressee_id=addressee.id,
        status="pending",
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return row


def list_incoming_requests(db: Session, user_id: uuid.UUID) -> list[Friendship]:
    stmt = (
        select(Friendship)
        .where(
            Friendship.addressee_id == user_id,
            Friendship.status == "pending",
        )
        .order_by(Friendship.created_at.desc())
    )
    return list(db.scalars(stmt).all())


def list_accepted_friends(db: Session, user_id: uuid.UUID) -> list[User]:
    stmt = (
        select(Friendship)
        .where(
            Friendship.status == "accepted",
            or_(
                Friendship.requester_id == user_id,
                Friendship.addressee_id == user_id,
            ),
        )
    )
    rows = db.scalars(stmt).all()
    friend_ids: list[uuid.UUID] = []
    for row in rows:
        fid = row.addressee_id if row.requester_id == user_id else row.requester_id
        friend_ids.append(fid)
    if not friend_ids:
        return []
    users = db.scalars(select(User).where(User.id.in_(friend_ids))).all()
    by_id = {u.id: u for u in users}
    return [by_id[fid] for fid in friend_ids if fid in by_id]


def accept_request(db: Session, user_id: uuid.UUID, request_id: int) -> Friendship:
    row = db.get(Friendship, request_id)
    if row is None or row.addressee_id != user_id or row.status != "pending":
        raise HTTPException(status_code=404, detail="Friend request not found")
    row.status = "accepted"
    row.updated_at = datetime.now(timezone.utc)
    db.commit()
    db.refresh(row)
    return row


def decline_request(db: Session, user_id: uuid.UUID, request_id: int) -> None:
    row = db.get(Friendship, request_id)
    if row is None or row.addressee_id != user_id or row.status != "pending":
        raise HTTPException(status_code=404, detail="Friend request not found")
    row.status = "declined"
    row.updated_at = datetime.now(timezone.utc)
    db.commit()
