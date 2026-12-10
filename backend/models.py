import uuid
from datetime import date, datetime
from typing import Optional

from sqlalchemy import BigInteger, Boolean, Date, DateTime, ForeignKey, Integer, String, Text, UniqueConstraint, func, text
from sqlalchemy.dialects.postgresql import JSONB, UUID
from sqlalchemy.orm import Mapped, mapped_column

from database import Base


class Release(Base):
    __tablename__ = "releases"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    title: Mapped[str] = mapped_column(String(512), nullable=False)
    artist: Mapped[str] = mapped_column(String(512), nullable=False)
    hype_count: Mapped[int] = mapped_column(
        Integer, nullable=False, default=0, server_default=text("0")
    )
    artwork_url: Mapped[str] = mapped_column(Text, nullable=False)
    release_date: Mapped[Optional[date]] = mapped_column(Date, nullable=True)
    status: Mapped[str] = mapped_column(String(128), nullable=False)
    countdown: Mapped[str] = mapped_column(String(128), nullable=False)


class UserArtistPreference(Base):
    """Per-user follow (release alerts) and favorite artist flags."""

    __tablename__ = "user_artist_preferences"

    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        primary_key=True,
    )
    apple_music_artist_id: Mapped[str] = mapped_column(
        String(128), primary_key=True, index=True
    )
    spotify_artist_id: Mapped[Optional[str]] = mapped_column(
        String(128), nullable=True, index=True
    )
    artist_name: Mapped[str] = mapped_column(String(512), nullable=False)
    image_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    notify_on_release: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=text("false")
    )
    is_favorite: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=text("false")
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
    )
    release_alert_baseline_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
    )


class CatalogRelease(Base):
    """Globally observed catalog release (dedupe key: apple_music_album_id)."""

    __tablename__ = "catalog_releases"

    apple_music_album_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    apple_music_artist_id: Mapped[str] = mapped_column(String(128), nullable=False, index=True)
    artist_name: Mapped[str] = mapped_column(String(512), nullable=False)
    release_title: Mapped[str] = mapped_column(String(512), nullable=False)
    release_date: Mapped[Optional[date]] = mapped_column(Date, nullable=True)
    album_type: Mapped[str] = mapped_column(
        String(32), nullable=False, server_default=text("'album'")
    )
    artwork_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    upc: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    spotify_album_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True, index=True)
    spotify_artist_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    spotify_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    apple_music_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    first_seen_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )


class ArtistPollState(Base):
    """Per-artist poll cursor and baseline for release detection."""

    __tablename__ = "artist_poll_states"

    apple_music_artist_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    baseline_completed_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    last_polled_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    consecutive_failures: Mapped[int] = mapped_column(
        Integer, nullable=False, default=0, server_default=text("0")
    )


class ArtistCatalogLink(Base):
    """Cached Apple Music artist id with optional Spotify cross-link."""

    __tablename__ = "artist_catalog_links"

    apple_music_artist_id: Mapped[str] = mapped_column(String(128), primary_key=True)
    spotify_artist_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True, index=True)
    resolved_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )


class Alert(Base):
    """Per-user in-app alert inbox."""

    __tablename__ = "alerts"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    type: Mapped[str] = mapped_column(String(32), nullable=False, index=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now(), index=True
    )
    read_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    title: Mapped[str] = mapped_column(String(512), nullable=False)
    body: Mapped[str] = mapped_column(Text, nullable=False, server_default=text("''"))
    artwork_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    actor_user_id: Mapped[Optional[uuid.UUID]] = mapped_column(
        UUID(as_uuid=True), ForeignKey("users.id", ondelete="SET NULL"), nullable=True
    )
    actor_username: Mapped[Optional[str]] = mapped_column(String(20), nullable=True)
    actor_avatar_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    review_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("reviews.id", ondelete="CASCADE"), nullable=True
    )
    comment_id: Mapped[Optional[int]] = mapped_column(
        Integer, ForeignKey("review_comments.id", ondelete="CASCADE"), nullable=True
    )
    apple_music_artist_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    apple_music_album_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    spotify_artist_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    spotify_album_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    release_date: Mapped[Optional[date]] = mapped_column(Date, nullable=True)
    spotify_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    apple_music_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)


class Review(Base):
    """User-written album or song review keyed by catalog ids."""

    __tablename__ = "reviews"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    review_kind: Mapped[str] = mapped_column(
        String(16), nullable=False, server_default=text("'album'"), index=True
    )
    apple_music_album_id: Mapped[Optional[str]] = mapped_column(
        String(128), nullable=True, index=True
    )
    apple_music_track_id: Mapped[Optional[str]] = mapped_column(
        String(128), nullable=True, index=True
    )
    spotify_album_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True, index=True)
    spotify_track_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True, index=True)
    album_title: Mapped[str] = mapped_column(String(512), nullable=False)
    parent_album_title: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    artist_name: Mapped[str] = mapped_column(String(512), nullable=False)
    image_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    release_date: Mapped[str] = mapped_column(String(32), nullable=False, server_default=text("''"))
    score: Mapped[float] = mapped_column(nullable=False)
    body: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now(), index=True
    )


class ReviewLike(Base):
    """One like per user per review."""

    __tablename__ = "review_likes"
    __table_args__ = (
        UniqueConstraint("review_id", "user_id", name="uq_review_likes_review_user"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    review_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("reviews.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )


class ReviewComment(Base):
    """Top-level comment or reply (``parent_id`` set for replies)."""

    __tablename__ = "review_comments"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    review_id: Mapped[int] = mapped_column(
        Integer,
        ForeignKey("reviews.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    parent_id: Mapped[Optional[int]] = mapped_column(
        Integer,
        ForeignKey("review_comments.id", ondelete="CASCADE"),
        nullable=True,
        index=True,
    )
    body: Mapped[str] = mapped_column(Text, nullable=False)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
    )


class DropRequest(Base):
    """User-suggested upcoming albums for the curator to review."""

    __tablename__ = "drop_requests"

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    user_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    album_title: Mapped[str] = mapped_column(String(512), nullable=False)
    artist_name: Mapped[str] = mapped_column(String(512), nullable=False)
    note: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )


class Friendship(Base):
    """Directed friend request; ``accepted`` means mutual friends."""

    __tablename__ = "friendships"
    __table_args__ = (
        UniqueConstraint("requester_id", "addressee_id", name="uq_friendships_requester_addressee"),
    )

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    requester_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    addressee_id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True),
        ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    status: Mapped[str] = mapped_column(String(32), nullable=False, server_default=text("'pending'"))
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
    )


class User(Base):
    __tablename__ = "users"

    id: Mapped[uuid.UUID] = mapped_column(
        UUID(as_uuid=True), primary_key=True, default=uuid.uuid4
    )
    apple_user_id: Mapped[Optional[str]] = mapped_column(
        String(255), unique=True, nullable=True, index=True
    )
    google_user_id: Mapped[Optional[str]] = mapped_column(
        String(255), unique=True, nullable=True, index=True
    )
    email: Mapped[Optional[str]] = mapped_column(String(320), nullable=True)
    # username doubles as display name (lowercase, 3-20 chars, [a-z0-9_])
    username: Mapped[Optional[str]] = mapped_column(
        String(20), unique=True, nullable=True, index=True
    )
    avatar_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    favorite_genres: Mapped[list] = mapped_column(
        JSONB, nullable=False, default=list, server_default=text("'[]'::jsonb")
    )
    onboarding_complete: Mapped[bool] = mapped_column(
        Boolean, nullable=False, default=False, server_default=text("false")
    )
    spotify_refresh_token: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    apple_music_user_token: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    # "spotify" | "apple_music" when both are linked; auto-set when only one is linked.
    primary_music_service: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    listening_song_title: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    listening_artist_name: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    listening_artwork_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    listening_is_playing: Mapped[Optional[bool]] = mapped_column(Boolean, nullable=True)
    listening_progress_ms: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    listening_duration_ms: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    listening_progress_snapshot_ms: Mapped[Optional[int]] = mapped_column(
        BigInteger, nullable=True
    )
    listening_updated_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    listening_source_track_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    listening_isrc: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    listening_preview_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    listening_album_title: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    last_seen_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    apple_history_song_title: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    apple_history_artist_name: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    apple_history_artwork_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    apple_history_duration_ms: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    apple_history_source_track_id: Mapped[Optional[str]] = mapped_column(String(128), nullable=True)
    apple_history_isrc: Mapped[Optional[str]] = mapped_column(String(32), nullable=True)
    apple_history_preview_url: Mapped[Optional[str]] = mapped_column(Text, nullable=True)
    apple_history_album_title: Mapped[Optional[str]] = mapped_column(String(512), nullable=True)
    apple_history_synced_at: Mapped[Optional[datetime]] = mapped_column(
        DateTime(timezone=True), nullable=True
    )
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), nullable=False, server_default=func.now()
    )
    updated_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True),
        nullable=False,
        server_default=func.now(),
        onupdate=func.now(),
    )
