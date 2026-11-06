"""Pydantic request/response models for the user/auth surface."""

from __future__ import annotations

from datetime import date, datetime
from typing import Literal, Optional
from uuid import UUID

from pydantic import BaseModel, Field, model_validator

from models import User


USERNAME_PATTERN = r"^[a-z0-9_]{3,20}$"


class UserOut(BaseModel):
    id: UUID
    email: Optional[str] = None
    username: Optional[str] = None
    avatar_url: Optional[str] = None
    favorite_genres: list[str] = []
    onboarding_complete: bool = False
    spotify_connected: bool = False
    apple_music_connected: bool = False
    primary_music_service: Optional[str] = None
    created_at: datetime


def user_to_out(u: User) -> UserOut:
    return UserOut(
        id=u.id,
        email=u.email,
        username=u.username,
        avatar_url=u.avatar_url,
        favorite_genres=list(u.favorite_genres or []),
        onboarding_complete=u.onboarding_complete,
        spotify_connected=u.spotify_refresh_token is not None,
        apple_music_connected=u.apple_music_user_token is not None,
        primary_music_service=u.primary_music_service,
        created_at=u.created_at,
    )


class AppleAuthIn(BaseModel):
    identity_token: str
    nonce: Optional[str] = None
    # Apple returns email only on first authorization. Client may pass it through.
    email: Optional[str] = None


class GoogleAuthIn(BaseModel):
    identity_token: str
    # Client may pass email from the Google profile when the token omits it.
    email: Optional[str] = None


class AppleAuthOut(BaseModel):
    access_token: str
    user: UserOut


class DevAuthIn(BaseModel):
    email: Optional[str] = None


class UpdateUserIn(BaseModel):
    username: Optional[str] = Field(default=None, pattern=USERNAME_PATTERN)
    favorite_genres: Optional[list[str]] = None
    onboarding_complete: Optional[bool] = None
    primary_music_service: Optional[Literal["spotify", "apple_music"]] = None


class SpotifyExchangeIn(BaseModel):
    code: str
    code_verifier: str
    redirect_uri: str


class SpotifyExchangeOut(BaseModel):
    connected: bool


class AppleMusicDeveloperTokenOut(BaseModel):
    token: str


class AppleMusicConnectIn(BaseModel):
    music_user_token: str


class AppleMusicConnectOut(BaseModel):
    connected: bool


class ListeningUpdateIn(BaseModel):
    song_title: str
    artist_name: str
    artwork_url: str = ""
    is_playing: bool
    progress_ms: Optional[int] = None
    duration_ms: Optional[int] = None
    progress_snapshot_ms: Optional[int] = None
    source_track_id: Optional[str] = None
    isrc: Optional[str] = None
    preview_url: Optional[str] = None
    album_title: Optional[str] = None


class ListeningUpdateOut(BaseModel):
    ok: bool = True


class CheckUsernameOut(BaseModel):
    available: bool


class UserSearchOut(BaseModel):
    id: UUID
    username: str
    avatar_url: Optional[str] = None
    friendship_status: Literal["none", "pending_outgoing", "pending_incoming", "friends"]


class FriendRequestCreateIn(BaseModel):
    username: str = Field(min_length=3, max_length=20, pattern=USERNAME_PATTERN)


class FriendRequestOut(BaseModel):
    id: int
    requester_id: UUID
    requester_username: Optional[str] = None
    requester_avatar_url: Optional[str] = None
    created_at: datetime
    status: str = "pending"


class FriendOut(BaseModel):
    id: UUID
    username: str
    avatar_url: Optional[str] = None


class FriendRequestActionOut(BaseModel):
    ok: bool = True
    status: str = "accepted"


class AlbumOut(BaseModel):
    """Simplified album record returned by `/api/search/albums`.

    Mirrors what the iOS `Album` struct expects: just enough to render a
    card (cover + name + artist + year).
    """

    name: str
    artist: str
    release_date: str
    spotify_id: str
    image_url: Optional[str] = None


class AlbumTrackOut(BaseModel):
    track_number: int
    name: str
    duration_ms: int = 0


class AlbumStatsOut(BaseModel):
    average_score: Optional[float] = None
    review_count: int = 0


class AlbumDetailOut(BaseModel):
    """Full album page: catalog metadata + tracklist + TapIn review stats."""

    name: str
    artist: str
    release_date: str
    spotify_id: str
    image_url: Optional[str] = None
    artist_spotify_id: Optional[str] = None
    apple_music_album_id: Optional[str] = None
    apple_music_url: Optional[str] = None
    spotify_album_id: Optional[str] = None
    spotify_url: Optional[str] = None
    tracks: list[AlbumTrackOut] = []
    stats: AlbumStatsOut


class ArtistOut(BaseModel):
    """Simplified artist record returned by `/api/search/artists`."""

    name: str
    spotify_id: str
    image_url: Optional[str] = None
    genres: list[str] = []
    follower_count: Optional[int] = None


class ArtistAlbumOut(AlbumOut):
    """Album on an artist page with TapIn aggregate stats."""

    stats: AlbumStatsOut


class ArtistDetailOut(BaseModel):
    """Full artist page: Spotify metadata and discography."""

    name: str
    spotify_id: str
    image_url: Optional[str] = None
    genres: list[str] = []
    follower_count: Optional[int] = None
    popularity: Optional[int] = None
    popular_albums: list[ArtistAlbumOut] = []
    is_following: bool = False
    is_favorite: bool = False


class ArtistPreferenceIn(BaseModel):
    """Client-provided display fields when following or favoriting an artist."""

    name: str
    image_url: Optional[str] = None


class FavoriteArtistOut(BaseModel):
    """``spotify_id`` carries the catalog artist id (Apple Music) for iOS compatibility."""

    spotify_id: str
    apple_music_artist_id: Optional[str] = None
    name: str
    image_url: Optional[str] = None


AlertType = Literal["artist_release", "social_like", "social_comment"]


class AlertOut(BaseModel):
    id: UUID
    type: AlertType
    created_at: datetime
    read_at: Optional[datetime] = None
    title: str
    body: str
    artwork_url: Optional[str] = None
    actor_user_id: Optional[UUID] = None
    actor_username: Optional[str] = None
    actor_avatar_url: Optional[str] = None
    review_id: Optional[int] = None
    comment_id: Optional[int] = None
    spotify_artist_id: Optional[str] = None
    spotify_album_id: Optional[str] = None
    apple_music_album_id: Optional[str] = None
    release_date: Optional[date] = None
    spotify_url: Optional[str] = None
    apple_music_url: Optional[str] = None


class AlertsReadAllIn(BaseModel):
    type: Optional[AlertType] = None


class AlertsReadAllOut(BaseModel):
    marked_read: int


class SongOut(BaseModel):
    """Simplified track record returned by `/api/search/songs`.

    Spotify calls these "tracks"; we expose them as "songs" because that's
    the term the user-facing UI uses.
    """

    name: str
    artist: str
    album: str
    release_date: str
    spotify_id: str
    spotify_album_id: str = ""
    image_url: Optional[str] = None
    preview_url: Optional[str] = None
    duration_ms: int = 0


class TrackPreviewOut(BaseModel):
    preview_url: Optional[str] = None


ReviewKind = Literal["album", "song"]


class ReviewCreateIn(BaseModel):
    review_kind: ReviewKind = "album"
    apple_music_album_id: str = Field(default="", max_length=128)
    apple_music_track_id: Optional[str] = Field(default=None, max_length=128)
    spotify_album_id: str = Field(default="", max_length=128)
    spotify_track_id: Optional[str] = Field(default=None, max_length=128)
    album_title: str = Field(min_length=1, max_length=512)
    parent_album_title: Optional[str] = Field(default=None, max_length=512)
    artist_name: str = Field(min_length=1, max_length=512)
    image_url: Optional[str] = Field(default=None, max_length=4096)
    release_date: str = Field(default="", max_length=32)
    score: float = Field(ge=0, le=10)
    body: str = Field(min_length=1, max_length=20_000)

    @model_validator(mode="after")
    def validate_catalog_ids(self) -> "ReviewCreateIn":
        album_id = (
            self.apple_music_album_id.strip()
            or self.spotify_album_id.strip()
        )
        track_id = (
            (self.apple_music_track_id or "").strip()
            or (self.spotify_track_id or "").strip()
        )
        if self.review_kind == "album":
            if not album_id:
                raise ValueError(
                    "apple_music_album_id or spotify_album_id is required for album reviews"
                )
        elif self.review_kind == "song":
            if not track_id:
                raise ValueError(
                    "apple_music_track_id or spotify_track_id is required for song reviews"
                )
        else:
            raise ValueError("review_kind must be album or song")
        return self


class ReviewOut(BaseModel):
    id: int
    user_id: UUID
    username: Optional[str] = None
    avatar_url: Optional[str] = None
    review_kind: ReviewKind = "album"
    spotify_album_id: str
    spotify_track_id: Optional[str] = None
    apple_music_album_id: Optional[str] = None
    apple_music_track_id: Optional[str] = None
    album_title: str
    parent_album_title: Optional[str] = None
    artist_name: str
    image_url: Optional[str] = None
    release_date: str
    score: float
    body: str
    created_at: datetime
    like_count: int = 0
    comment_count: int = 0
    viewer_liked: bool = False


class ReviewLikeOut(BaseModel):
    review_id: int
    liked: bool
    like_count: int


class ReviewCommentCreateIn(BaseModel):
    body: str = Field(min_length=1, max_length=4000)
    parent_id: Optional[int] = None


class ReviewCommentUpdateIn(BaseModel):
    body: str = Field(min_length=1, max_length=4000)


class ReviewCommentOut(BaseModel):
    id: int
    review_id: int
    user_id: UUID
    username: Optional[str] = None
    parent_id: Optional[int] = None
    body: str
    created_at: datetime
    updated_at: datetime
    is_own: bool = False


def normalize_review_score(score: float) -> float:
    """0 and 10 are whole numbers; otherwise one decimal place."""
    if score < 0 or score > 10:
        raise ValueError("score must be between 0 and 10")
    if score <= 0.05:
        return 0.0
    if score >= 9.95:
        return 10.0
    rounded = round(score, 1)
    if abs(score - rounded) > 0.051:
        raise ValueError("score allows one decimal place except 0 and 10")
    return rounded


class DropRequestCreateIn(BaseModel):
    """Authenticated client suggests an album for the releases feed."""

    album_title: str = Field(min_length=1, max_length=512)
    artist_name: str = Field(min_length=1, max_length=512)
    note: Optional[str] = Field(default=None, max_length=4000)


class DropRequestCreatedOut(BaseModel):
    id: int
    message: str = "Thanks — we'll take a look."


class DropRequestAdminOut(BaseModel):
    """Row returned to the curator via `GET /admin/drop-requests`."""

    id: int
    user_id: UUID
    username: Optional[str] = None
    email: Optional[str] = None
    album_title: str
    artist_name: str
    note: Optional[str] = None
    created_at: datetime
