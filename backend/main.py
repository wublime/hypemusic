from pathlib import Path

from dotenv import load_dotenv

# Load backend/.env before any module reads os.environ at import time.
load_dotenv(Path(__file__).resolve().parent / ".env")

import os
import re
import time
import uuid
from contextlib import asynccontextmanager
from functools import lru_cache
from datetime import datetime, timezone
from typing import Any

import httpx
import uvicorn
from fastapi import Depends, FastAPI, File, Header, HTTPException, Request, UploadFile
from fastapi.staticfiles import StaticFiles
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from apple_music import mint_developer_token
from apple_music_user import shareable_artwork_url, sync_apple_listening_history
from auth import (
    create_app_jwt,
    get_current_user,
    get_optional_current_user,
    verify_apple_identity_token,
    verify_google_identity_token,
)
from database import Base, engine, ensure_schema, get_db
from models import (  # noqa: F401
    Alert,
    DropRequest,
    Friendship,
    Release,
    Review,
    ReviewComment,
    ReviewLike,
    User,
    UserArtistPreference,
)
from alert_service import list_alerts, mark_alert_read, mark_all_alerts_read
from review_engagement import (
    create_review_comment,
    delete_review_comment,
    enrich_reviews,
    list_review_comments,
    toggle_review_like,
    update_review_comment,
)
from friends_service import (
    accept_request,
    decline_request,
    friendship_status_for,
    list_accepted_friends,
    list_incoming_requests,
    search_users,
    send_friend_request,
)
from music_service import (
    apply_primary_after_connect,
    effective_music_service,
    user_has_apple_music,
    user_has_spotify,
)
from schemas import (
    AlbumDetailOut,
    AlbumOut,
    AlbumStatsOut,
    AppleAuthIn,
    AppleAuthOut,
    GoogleAuthIn,
    AppleMusicConnectIn,
    AppleMusicConnectOut,
    AppleMusicDeveloperTokenOut,
    DevAuthIn,
    ArtistAlbumOut,
    ArtistDetailOut,
    ArtistOut,
    AlertOut,
    AlertsReadAllIn,
    AlertsReadAllOut,
    ArtistPreferenceIn,
    FavoriteArtistOut,
    CheckUsernameOut,
    DropRequestAdminOut,
    DropRequestCreateIn,
    DropRequestCreatedOut,
    FriendOut,
    FriendRequestActionOut,
    FriendRequestCreateIn,
    FriendRequestOut,
    ListeningUpdateIn,
    ListeningUpdateOut,
    ReviewCommentCreateIn,
    ReviewCommentOut,
    ReviewCommentUpdateIn,
    ReviewCreateIn,
    ReviewLikeOut,
    ReviewOut,
    SongOut,
    TrackPreviewOut,
    normalize_review_score,
    SpotifyExchangeIn,
    SpotifyExchangeOut,
    UpdateUserIn,
    UserOut,
    UserSearchOut,
    USERNAME_PATTERN,
    user_to_out,
)
from spotify_service import spotify_service
from spotify_user import (
    fetch_currently_playing,
    fetch_recently_played,
    parse_currently_playing_payload,
    parse_recently_played_payload,
    refresh_user_access_token,
)

LISTENING_STALE_SECONDS = 45
PRESENCE_ONLINE_SECONDS = 90


def _utc_timestamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _iso_dt(dt: datetime | None) -> str:
    if dt is None:
        return _utc_timestamp()
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def _aware_utc(dt: datetime) -> datetime:
    if dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _user_is_app_active(user: User) -> bool:
    seen = user.last_seen_at
    if seen is None:
        return False
    age = (datetime.now(timezone.utc) - _aware_utc(seen)).total_seconds()
    return age <= PRESENCE_ONLINE_SECONDS


def _listening_snapshot_age_seconds(user: User) -> float | None:
    updated = user.listening_updated_at
    if updated is None:
        return None
    return (datetime.now(timezone.utc) - _aware_utc(updated)).total_seconds()


def _touch_last_seen(user: User) -> None:
    user.last_seen_at = datetime.now(timezone.utc)


def _connect_prompt_feed_row(user: User, *, viewer_id: uuid.UUID | None = None) -> list[dict]:
    spotify = user_has_spotify(user)
    apple = user_has_apple_music(user)
    if spotify and apple and effective_music_service(user) is None:
        return [
            _feed_row(
                user,
                song_title="Choose your music service",
                artist_name="Open Profile → Music services and pick Spotify or Apple Music",
                artwork_url="",
                is_playing=False,
                progress_ms=None,
                duration_ms=None,
                progress_snapshot_ms=None,
                viewer_id=viewer_id,
            )
        ]
    if not spotify and not apple:
        return [
            _feed_row(
                user,
                song_title="Connect a music service",
                artist_name="Open Profile → Music services to link Spotify or Apple Music",
                artwork_url="",
                is_playing=False,
                progress_ms=None,
                duration_ms=None,
                progress_snapshot_ms=None,
                viewer_id=viewer_id,
            )
        ]
    return [
        _feed_row(
            user,
            song_title="Connect your preferred service",
            artist_name="Link the service you chose in Profile → Music services",
            artwork_url="",
            is_playing=False,
            progress_ms=None,
            duration_ms=None,
            progress_snapshot_ms=None,
            viewer_id=viewer_id,
        )
    ]


def _apple_feed_artwork(stored_url: str | None, source_track_id: str | None) -> str:
    return shareable_artwork_url(stored_url, catalog_song_id=source_track_id)


def _apple_history_feed_row(
    user: User,
    *,
    viewer_id: uuid.UUID | None,
    last_listened_at: datetime,
) -> dict:
    snap = int(last_listened_at.timestamp() * 1000)
    duration = user.apple_history_duration_ms
    return _feed_row(
        user,
        song_title=user.apple_history_song_title or "Unknown track",
        artist_name=user.apple_history_artist_name or "Unknown artist",
        artwork_url=_apple_feed_artwork(
            user.apple_history_artwork_url, user.apple_history_source_track_id
        ),
        is_playing=False,
        progress_ms=0,
        duration_ms=duration if duration and duration > 0 else None,
        progress_snapshot_ms=snap,
        viewer_id=viewer_id,
        music_source="apple_music",
        source_track_id=user.apple_history_source_track_id,
        isrc=user.apple_history_isrc,
        preview_url=user.apple_history_preview_url,
        album_title=user.apple_history_album_title,
        playback_state="history",
        is_app_active=_user_is_app_active(user),
        last_listened_at=_iso_dt(last_listened_at),
        updated_at=_iso_dt(last_listened_at),
    )


def _apple_snapshot_history_row(
    user: User,
    *,
    viewer_id: uuid.UUID | None,
    last_listened_at: datetime,
) -> dict:
    snap = user.listening_progress_snapshot_ms
    if snap is None or snap <= 0:
        snap = int(last_listened_at.timestamp() * 1000)
    duration = user.listening_duration_ms
    return _feed_row(
        user,
        song_title=user.listening_song_title or "Unknown track",
        artist_name=user.listening_artist_name or "Unknown artist",
        artwork_url=_apple_feed_artwork(
            user.listening_artwork_url, user.listening_source_track_id
        ),
        is_playing=False,
        progress_ms=0,
        duration_ms=duration if duration and duration > 0 else None,
        progress_snapshot_ms=snap,
        viewer_id=viewer_id,
        music_source="apple_music",
        source_track_id=user.listening_source_track_id,
        isrc=user.listening_isrc,
        preview_url=user.listening_preview_url,
        album_title=user.listening_album_title,
        playback_state="history",
        is_app_active=_user_is_app_active(user),
        last_listened_at=_iso_dt(last_listened_at),
        updated_at=_iso_dt(last_listened_at),
    )


def _apple_music_feed_rows(
    user: User, db: Session, *, viewer_id: uuid.UUID | None = None
) -> list[dict]:
    """Live snapshot when the user is in-app; otherwise last track from Apple history."""
    active = _user_is_app_active(user)
    snap_age = _listening_snapshot_age_seconds(user)
    fresh = snap_age is not None and snap_age <= LISTENING_STALE_SECONDS

    title = (user.listening_song_title or "").strip()
    meaningful = title and title != "Nothing playing"
    if active and fresh and (meaningful or bool(user.listening_is_playing)):
        updated = user.listening_updated_at or datetime.now(timezone.utc)
        snap = user.listening_progress_snapshot_ms
        if snap is None or snap <= 0:
            snap = int(updated.timestamp() * 1000)
        return [
            _feed_row(
                user,
                song_title=user.listening_song_title,
                artist_name=user.listening_artist_name or "Unknown artist",
                artwork_url=_apple_feed_artwork(
                    user.listening_artwork_url, user.listening_source_track_id
                ),
                is_playing=bool(user.listening_is_playing),
                progress_ms=user.listening_progress_ms,
                duration_ms=user.listening_duration_ms,
                progress_snapshot_ms=snap,
                viewer_id=viewer_id,
                music_source="apple_music",
                source_track_id=user.listening_source_track_id,
                isrc=user.listening_isrc,
                preview_url=user.listening_preview_url,
                album_title=user.listening_album_title,
                playback_state="live",
                is_app_active=True,
                updated_at=_iso_dt(updated),
            )
        ]

    try:
        if sync_apple_listening_history(user, min_interval_seconds=60):
            db.commit()
    except HTTPException:
        pass
    except Exception:
        pass

    if user.apple_history_song_title and user.apple_history_synced_at:
        return [
            _apple_history_feed_row(
                user,
                viewer_id=viewer_id,
                last_listened_at=_aware_utc(user.apple_history_synced_at),
            )
        ]

    if user.listening_song_title and user.listening_updated_at:
        return [
            _apple_snapshot_history_row(
                user,
                viewer_id=viewer_id,
                last_listened_at=_aware_utc(user.listening_updated_at),
            )
        ]

    return [
        _feed_row(
            user,
            song_title="No recent listens",
            artist_name="Play something in Apple Music — enable Use Listening History in Settings → Music",
            artwork_url="",
            is_playing=False,
            progress_ms=0,
            duration_ms=0,
            progress_snapshot_ms=int(time.time() * 1000),
            music_source="apple_music",
            viewer_id=viewer_id,
            playback_state="idle",
            is_app_active=active,
            updated_at=_utc_timestamp(),
        )
    ]


def _now_playing_rows_for_user(
    user: User, db: Session, *, viewer_id: uuid.UUID
) -> list[dict]:
    """Build feed row(s) for one user based on their linked music service."""
    service = effective_music_service(user)
    if service is None:
        return _connect_prompt_feed_row(user, viewer_id=viewer_id)
    if service == "apple_music":
        return _apple_music_feed_rows(user, db, viewer_id=viewer_id)
    return _spotify_feed_rows(user, db, viewer_id=viewer_id)


def _spotify_history_feed_row(
    user: User,
    parsed: dict[str, Any],
    *,
    viewer_id: uuid.UUID | None,
) -> dict:
    played_at_raw = parsed.get("played_at")
    if played_at_raw:
        raw = str(played_at_raw).strip()
        if raw.endswith("Z"):
            raw = raw[:-1] + "+00:00"
        last_listened_at = datetime.fromisoformat(raw)
        if last_listened_at.tzinfo is None:
            last_listened_at = last_listened_at.replace(tzinfo=timezone.utc)
    else:
        snap = int(parsed.get("progress_snapshot_ms") or 0)
        if snap > 0:
            last_listened_at = datetime.fromtimestamp(snap / 1000.0, tz=timezone.utc)
        else:
            last_listened_at = datetime.now(timezone.utc)

    snap = int(parsed.get("progress_snapshot_ms") or 0)
    if snap <= 0:
        snap = int(last_listened_at.timestamp() * 1000)
    duration = parsed.get("duration_ms")
    duration_val = int(duration) if duration else None

    return _feed_row(
        user,
        song_title=str(parsed["song_title"]),
        artist_name=str(parsed.get("artist_name") or "Unknown artist"),
        artwork_url=str(parsed.get("artwork_url") or ""),
        is_playing=False,
        progress_ms=0,
        duration_ms=duration_val if duration_val and duration_val > 0 else None,
        progress_snapshot_ms=snap,
        music_source="spotify",
        source_track_id=parsed.get("source_track_id"),
        isrc=parsed.get("isrc"),
        preview_url=parsed.get("preview_url"),
        album_title=parsed.get("album_title"),
        spotify_album_id=parsed.get("spotify_album_id"),
        playback_state="history",
        is_app_active=_user_is_app_active(user),
        last_listened_at=_iso_dt(last_listened_at),
        updated_at=_iso_dt(last_listened_at),
    )


def _spotify_recently_played_feed_rows(
    user: User,
    access_token: str,
    *,
    viewer_id: uuid.UUID | None,
) -> list[dict] | None:
    body, status = fetch_recently_played(access_token)
    if status != 200 or not body:
        return None
    parsed = parse_recently_played_payload(body)
    if not parsed:
        return None
    title = str(parsed.get("song_title") or "").strip()
    if not title or title in ("Playing something else",):
        return None
    return [_spotify_history_feed_row(user, parsed, viewer_id=viewer_id)]


def _spotify_feed_rows(user: User, db: Session, *, viewer_id: uuid.UUID | None = None) -> list[dict]:
    if not user.spotify_refresh_token:
        return _connect_prompt_feed_row(user, viewer_id=viewer_id)

    try:
        access, new_refresh = refresh_user_access_token(user.spotify_refresh_token)
        if new_refresh:
            user.spotify_refresh_token = new_refresh
            db.commit()
    except HTTPException as exc:
        if exc.status_code == 503:
            raise
        return [
            _feed_row(
                user,
                song_title="Reconnect Spotify",
                artist_name="We couldn’t refresh your Spotify session — open Profile and link again.",
                artwork_url="",
                is_playing=False,
                progress_ms=None,
                duration_ms=None,
                progress_snapshot_ms=None,
                music_source="spotify",
                viewer_id=viewer_id,
            )
        ]
    except Exception as e:
        raise HTTPException(status_code=502, detail=f"Spotify token failed: {e}")

    body, status = fetch_currently_playing(access)
    if status == 401:
        return [
            _feed_row(
                user,
                song_title="Reconnect Spotify",
                artist_name="Your session expired — link again from Profile",
                artwork_url="",
                is_playing=False,
                progress_ms=None,
                duration_ms=None,
                progress_snapshot_ms=None,
                music_source="spotify",
                viewer_id=viewer_id,
            )
        ]

    if body is None:
        if status == 204:
            recent = _spotify_recently_played_feed_rows(user, access, viewer_id=viewer_id)
            if recent:
                return recent
            now_ms = int(time.time() * 1000)
            return [
                _feed_row(
                    user,
                    song_title="Nothing playing",
                    artist_name="Start a track in Spotify on this phone",
                    artwork_url="",
                    is_playing=False,
                    progress_ms=0,
                    duration_ms=0,
                    progress_snapshot_ms=now_ms,
                    music_source="spotify",
                    viewer_id=viewer_id,
                    playback_state="idle",
                )
            ]
        return [
            _feed_row(
                user,
                song_title="Couldn’t reach Spotify",
                artist_name="Check your connection and try again",
                artwork_url="",
                is_playing=False,
                progress_ms=None,
                duration_ms=None,
                progress_snapshot_ms=None,
                music_source="spotify",
                viewer_id=viewer_id,
            )
        ]

    parsed = parse_currently_playing_payload(body)
    title = str(parsed.get("song_title") or "").strip()
    if title in ("Nothing playing", "Playing something else"):
        recent = _spotify_recently_played_feed_rows(user, access, viewer_id=viewer_id)
        if recent:
            return recent
        snap = int(parsed.get("progress_snapshot_ms") or 0)
        if snap <= 0:
            snap = int(time.time() * 1000)
        return [
            _feed_row(
                user,
                song_title=title or "Nothing playing",
                artist_name=str(parsed.get("artist_name") or "Start a track in Spotify"),
                artwork_url=str(parsed.get("artwork_url") or ""),
                is_playing=False,
                progress_ms=int(parsed.get("progress_ms") or 0),
                duration_ms=int(parsed.get("duration_ms") or 0) or None,
                progress_snapshot_ms=snap,
                music_source="spotify",
                viewer_id=viewer_id,
                playback_state="idle",
                is_app_active=_user_is_app_active(user),
                updated_at=_iso_dt(datetime.fromtimestamp(snap / 1000.0, tz=timezone.utc)),
            )
        ]

    snap = int(parsed.get("progress_snapshot_ms") or 0)
    if snap <= 0:
        snap = int(time.time() * 1000)
    playing = bool(parsed["is_playing"])
    updated_at = _iso_dt(datetime.fromtimestamp(snap / 1000.0, tz=timezone.utc))

    return [
        _feed_row(
            user,
            song_title=title,
            artist_name=str(parsed["artist_name"]),
            artwork_url=str(parsed["artwork_url"]),
            is_playing=playing,
            progress_ms=int(parsed["progress_ms"]),
            duration_ms=int(parsed["duration_ms"]) or None,
            progress_snapshot_ms=snap,
            music_source=str(parsed.get("music_source") or "spotify"),
            source_track_id=parsed.get("source_track_id"),
            isrc=parsed.get("isrc"),
            preview_url=parsed.get("preview_url"),
            album_title=parsed.get("album_title"),
            spotify_album_id=parsed.get("spotify_album_id"),
            viewer_id=viewer_id,
            playback_state="live",
            is_app_active=_user_is_app_active(user),
            updated_at=updated_at,
        )
    ]


def _optional_catalog_str(value: str | None) -> str | None:
    if value is None:
        return None
    s = str(value).strip()
    return s or None


def _display_handle(user: User, viewer_id: uuid.UUID) -> str:
    if user.username:
        return f"@{user.username}"
    if user.id == viewer_id:
        return "@you"
    return "@user"


def _feed_row(
    user: User,
    *,
    song_title: str,
    artist_name: str,
    artwork_url: str,
    is_playing: bool,
    progress_ms: int | None,
    duration_ms: int | None,
    progress_snapshot_ms: int | None,
    viewer_id: uuid.UUID | None = None,
    music_source: str | None = None,
    source_track_id: str | None = None,
    isrc: str | None = None,
    preview_url: str | None = None,
    album_title: str | None = None,
    spotify_album_id: str | None = None,
    playback_state: str = "live",
    is_app_active: bool = False,
    last_listened_at: str | None = None,
    updated_at: str | None = None,
) -> dict:
    uid = str(user.id)
    handle = _display_handle(user, viewer_id or user.id)
    row: dict = {
        "user_id": uid,
        "username": handle,
        "song_title": song_title,
        "artist_name": artist_name,
        "artwork_url": artwork_url,
        "is_playing": is_playing,
        "updated_at": updated_at or _utc_timestamp(),
        "playback_state": playback_state,
        "is_app_active": is_app_active,
    }
    if user.avatar_url:
        row["avatar_url"] = user.avatar_url
    if last_listened_at is not None:
        row["last_listened_at"] = last_listened_at
    if progress_ms is not None:
        row["progress_ms"] = progress_ms
    if duration_ms is not None:
        row["duration_ms"] = duration_ms
    if progress_snapshot_ms is not None:
        row["progress_snapshot_ms"] = progress_snapshot_ms
    if music_source is not None:
        row["music_source"] = music_source
    for key, raw in (
        ("source_track_id", source_track_id),
        ("isrc", isrc),
        ("preview_url", preview_url),
        ("album_title", album_title),
    ):
        normalized = _optional_catalog_str(raw)
        if normalized is not None:
            row[key] = normalized
    album_id = _optional_catalog_str(spotify_album_id)
    if album_id is not None:
        row["spotify_album_id"] = album_id
    return row


BACKEND_DIR = Path(__file__).resolve().parent
UPLOADS_DIR = BACKEND_DIR / "uploads"
AVATARS_DIR = UPLOADS_DIR / "avatars"
MAX_AVATAR_BYTES = 5 * 1024 * 1024
ALLOWED_AVATAR_TYPES = frozenset({"image/jpeg", "image/png", "image/webp"})
_AVATAR_EXT_BY_TYPE = {
    "image/jpeg": "jpg",
    "image/png": "png",
    "image/webp": "webp",
}


def _ensure_avatar_dirs() -> None:
    AVATARS_DIR.mkdir(parents=True, exist_ok=True)


def _delete_user_avatar_files(user_id: str) -> None:
    for ext in _AVATAR_EXT_BY_TYPE.values():
        path = AVATARS_DIR / f"{user_id}.{ext}"
        if path.is_file():
            path.unlink()


def _avatar_public_url(request: Request, filename: str) -> str:
    base = str(request.base_url).rstrip("/")
    return f"{base}/uploads/avatars/{filename}"


@asynccontextmanager
async def lifespan(app: FastAPI):
    Base.metadata.create_all(bind=engine)
    ensure_schema()
    _ensure_avatar_dirs()
    yield


app = FastAPI(lifespan=lifespan)
_ensure_avatar_dirs()
app.mount("/uploads", StaticFiles(directory=str(UPLOADS_DIR)), name="uploads")


def _release_to_api_dict(r: Release) -> dict:
    return {
        "title": r.title,
        "artist": r.artist,
        "artwork_url": r.artwork_url,
        "hype_count": r.hype_count,
        "release_date": r.release_date.isoformat() if r.release_date else None,
        "status": r.status,
        "countdown": r.countdown,
    }


@app.get("/releases")
def get_releases(db: Session = Depends(get_db)):
    rows = db.scalars(select(Release).order_by(Release.id)).all()
    return [_release_to_api_dict(r) for r in rows]


@app.post("/releases/drop-requests", response_model=DropRequestCreatedOut)
def create_drop_request(
    body: DropRequestCreateIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    album_title = body.album_title.strip()
    artist_name = body.artist_name.strip()
    if not album_title or not artist_name:
        raise HTTPException(
            status_code=422,
            detail="Album title and artist name cannot be empty",
        )
    note_raw = (body.note or "").strip()
    note = note_raw or None

    row = DropRequest(
        user_id=current_user.id,
        album_title=album_title,
        artist_name=artist_name,
        note=note,
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return DropRequestCreatedOut(id=row.id)


@app.get("/admin/drop-requests", response_model=list[DropRequestAdminOut])
def list_drop_requests_for_admin(
    db: Session = Depends(get_db),
    x_admin_secret: str | None = Header(default=None, alias="X-Admin-Secret"),
):
    """List recent suggestions. Set `ADMIN_DROP_REQUEST_SECRET` in the server
    env and pass the same value in the ``X-Admin-Secret`` header (e.g. curl).
    """
    expected = (os.environ.get("ADMIN_DROP_REQUEST_SECRET") or "").strip()
    if not expected or (x_admin_secret or "").strip() != expected:
        raise HTTPException(status_code=401, detail="Unauthorized")

    stmt = (
        select(DropRequest, User.username, User.email)
        .join(User, User.id == DropRequest.user_id)
        .order_by(DropRequest.created_at.desc())
        .limit(500)
    )
    rows = db.execute(stmt).all()
    return [
        DropRequestAdminOut(
            id=dr.id,
            user_id=dr.user_id,
            username=username,
            email=email,
            album_title=dr.album_title,
            artist_name=dr.artist_name,
            note=dr.note,
            created_at=dr.created_at,
        )
        for dr, username, email in rows
    ]


@app.get("/feed/now-playing")
def get_feed_now_playing(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Live now-playing for you and accepted friends."""
    db.refresh(current_user)
    viewer_id = current_user.id
    rows: list[dict] = []
    rows.extend(_now_playing_rows_for_user(current_user, db, viewer_id=viewer_id))
    friends = list_accepted_friends(db, current_user.id)
    for friend in friends:
        db.refresh(friend)
        rows.extend(_now_playing_rows_for_user(friend, db, viewer_id=viewer_id))
    return rows


def _issue_auth_response(user: User) -> AppleAuthOut:
    token = create_app_jwt(str(user.id))
    return AppleAuthOut(access_token=token, user=user_to_out(user))


@app.post("/auth/apple", response_model=AppleAuthOut)
def auth_apple(body: AppleAuthIn, db: Session = Depends(get_db)):
    payload = verify_apple_identity_token(body.identity_token)
    apple_sub = payload["sub"]
    email_from_apple = payload.get("email")
    email = body.email or email_from_apple

    user = db.scalar(select(User).where(User.apple_user_id == apple_sub))
    if user is None:
        user = User(apple_user_id=apple_sub, email=email, favorite_genres=[])
        db.add(user)
        db.commit()
        db.refresh(user)
    elif email and not user.email:
        user.email = email
        db.commit()
        db.refresh(user)

    return _issue_auth_response(user)


@app.post("/auth/google", response_model=AppleAuthOut)
def auth_google(body: GoogleAuthIn, db: Session = Depends(get_db)):
    payload = verify_google_identity_token(body.identity_token)
    google_sub = payload["sub"]
    email_from_google = payload.get("email")
    email = body.email or email_from_google
    picture = payload.get("picture")

    user = db.scalar(select(User).where(User.google_user_id == google_sub))
    if user is None:
        user = User(
            google_user_id=google_sub,
            email=email,
            avatar_url=picture if isinstance(picture, str) else None,
            favorite_genres=[],
        )
        db.add(user)
        db.commit()
        db.refresh(user)
    else:
        updated = False
        if email and not user.email:
            user.email = email
            updated = True
        if picture and isinstance(picture, str) and not user.avatar_url:
            user.avatar_url = picture
            updated = True
        if updated:
            db.commit()
            db.refresh(user)

    return _issue_auth_response(user)


DEV_AUTH_ENABLED = os.environ.get("DEV_AUTH_ENABLED", "0") == "1"


@app.post("/auth/dev", response_model=AppleAuthOut)
def auth_dev(body: DevAuthIn = DevAuthIn(), db: Session = Depends(get_db)):
    """Local-only session minting when Apple verification is unavailable."""
    if not DEV_AUTH_ENABLED:
        raise HTTPException(status_code=404, detail="Not found")
    apple_sub = f"dev-{uuid.uuid4()}"
    user = User(apple_user_id=apple_sub, email=body.email, favorite_genres=[])
    db.add(user)
    db.commit()
    db.refresh(user)
    return _issue_auth_response(user)


@app.get("/users/me", response_model=UserOut)
def get_me(current_user: User = Depends(get_current_user)):
    return user_to_out(current_user)


@app.patch("/users/me", response_model=UserOut)
def update_me(
    body: UpdateUserIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if body.username is not None:
        normalized = body.username.lower().strip()
        existing = db.scalar(
            select(User).where(
                User.username == normalized,
                User.id != current_user.id,
            )
        )
        if existing is not None:
            raise HTTPException(status_code=409, detail="Username already taken")
        current_user.username = normalized

    if body.favorite_genres is not None:
        # Drop dupes, normalize to lowercase, keep order.
        seen: set[str] = set()
        cleaned: list[str] = []
        for g in body.favorite_genres:
            key = g.lower().strip()
            if key and key not in seen:
                seen.add(key)
                cleaned.append(key)
        current_user.favorite_genres = cleaned

    if body.onboarding_complete is not None:
        current_user.onboarding_complete = body.onboarding_complete

    if body.primary_music_service is not None:
        pref = body.primary_music_service
        if pref == "spotify" and not user_has_spotify(current_user):
            raise HTTPException(
                status_code=422,
                detail="Connect Spotify before setting it as your preferred service",
            )
        if pref == "apple_music" and not user_has_apple_music(current_user):
            raise HTTPException(
                status_code=422,
                detail="Connect Apple Music before setting it as your preferred service",
            )
        current_user.primary_music_service = pref

    db.commit()
    db.refresh(current_user)
    return user_to_out(current_user)


@app.post("/users/me/avatar", response_model=UserOut)
async def upload_my_avatar(
    request: Request,
    file: UploadFile = File(...),
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    content_type = (file.content_type or "").lower()
    if content_type not in ALLOWED_AVATAR_TYPES:
        raise HTTPException(
            status_code=400,
            detail="Upload a JPEG, PNG, or WebP image",
        )
    data = await file.read()
    if not data:
        raise HTTPException(status_code=400, detail="Empty file")
    if len(data) > MAX_AVATAR_BYTES:
        raise HTTPException(status_code=400, detail="Image must be 5 MB or smaller")

    ext = _AVATAR_EXT_BY_TYPE[content_type]
    _delete_user_avatar_files(current_user.id)
    (AVATARS_DIR / f"{current_user.id}.{ext}").write_bytes(data)
    current_user.avatar_url = _avatar_public_url(request, f"{current_user.id}.{ext}")
    db.commit()
    db.refresh(current_user)
    return user_to_out(current_user)


@app.delete("/users/me/avatar", response_model=UserOut)
def delete_my_avatar(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _delete_user_avatar_files(current_user.id)
    current_user.avatar_url = None
    db.commit()
    db.refresh(current_user)
    return user_to_out(current_user)


@app.get("/users/check-username", response_model=CheckUsernameOut)
def check_username(q: str, db: Session = Depends(get_db)):
    normalized = q.lower().strip()
    if not re.fullmatch(USERNAME_PATTERN, normalized):
        return CheckUsernameOut(available=False)
    existing = db.scalar(select(User).where(User.username == normalized))
    return CheckUsernameOut(available=existing is None)


@app.get("/users/search", response_model=list[UserSearchOut])
def search_users_endpoint(
    q: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Prefix search usernames (min 2 chars). Excludes self."""
    users = search_users(db, current_user, q)
    return [
        UserSearchOut(
            id=u.id,
            username=u.username or "",
            avatar_url=u.avatar_url,
            friendship_status=friendship_status_for(db, current_user.id, u.id),
        )
        for u in users
        if u.username
    ]


@app.post("/friends/requests", response_model=FriendRequestOut)
def create_friend_request(
    body: FriendRequestCreateIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    row = send_friend_request(db, current_user, body.username)
    requester = db.get(User, row.requester_id)
    return FriendRequestOut(
        id=row.id,
        requester_id=row.requester_id,
        requester_username=requester.username if requester else None,
        requester_avatar_url=requester.avatar_url if requester else None,
        created_at=row.created_at,
        status=row.status,
    )


@app.get("/friends/requests/incoming", response_model=list[FriendRequestOut])
def list_incoming_friend_requests(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    rows = list_incoming_requests(db, current_user.id)
    out: list[FriendRequestOut] = []
    for row in rows:
        requester = db.get(User, row.requester_id)
        out.append(
            FriendRequestOut(
                id=row.id,
                requester_id=row.requester_id,
                requester_username=requester.username if requester else None,
                requester_avatar_url=requester.avatar_url if requester else None,
                created_at=row.created_at,
                status=row.status,
            )
        )
    return out


@app.get("/friends", response_model=list[FriendOut])
def list_friends(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    friends = list_accepted_friends(db, current_user.id)
    return [
        FriendOut(
            id=f.id,
            username=f.username or "",
            avatar_url=f.avatar_url,
        )
        for f in friends
        if f.username
    ]


@app.post("/friends/requests/{request_id}/accept", response_model=FriendRequestActionOut)
def accept_friend_request(
    request_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    accept_request(db, current_user.id, request_id)
    return FriendRequestActionOut(ok=True, status="accepted")


@app.post("/friends/requests/{request_id}/decline", response_model=FriendRequestActionOut)
def decline_friend_request(
    request_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    decline_request(db, current_user.id, request_id)
    return FriendRequestActionOut(ok=True, status="declined")


@app.post("/auth/spotify/exchange", response_model=SpotifyExchangeOut)
def spotify_exchange(
    body: SpotifyExchangeIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    client_id = os.environ.get("SPOTIFY_CLIENT_ID")
    client_secret = os.environ.get("SPOTIFY_CLIENT_SECRET")
    if not client_id or not client_secret:
        raise HTTPException(status_code=503, detail="Spotify is not configured on the server")

    with httpx.Client(timeout=10.0) as client:
        resp = client.post(
            "https://accounts.spotify.com/api/token",
            data={
                "grant_type": "authorization_code",
                "code": body.code,
                "redirect_uri": body.redirect_uri,
                "code_verifier": body.code_verifier,
                "client_id": client_id,
            },
            auth=(client_id, client_secret),
        )
    if resp.status_code != 200:
        raise HTTPException(status_code=400, detail=f"Spotify token exchange failed: {resp.text}")
    tokens = resp.json()
    refresh = tokens.get("refresh_token")
    if not refresh:
        raise HTTPException(status_code=400, detail="No refresh token in Spotify response")

    current_user.spotify_refresh_token = refresh
    apply_primary_after_connect(current_user, "spotify")
    db.commit()
    db.refresh(current_user)
    return SpotifyExchangeOut(connected=True)


@app.get("/auth/apple-music/developer-token", response_model=AppleMusicDeveloperTokenOut)
def apple_music_developer_token(
    current_user: User = Depends(get_current_user),
):
    _ = current_user
    return AppleMusicDeveloperTokenOut(token=mint_developer_token())


@app.post("/auth/apple-music/connect", response_model=AppleMusicConnectOut)
def apple_music_connect(
    body: AppleMusicConnectIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    token = body.music_user_token.strip()
    if not token:
        raise HTTPException(status_code=422, detail="music_user_token is required")
    current_user.apple_music_user_token = token
    apply_primary_after_connect(current_user, "apple_music")
    try:
        sync_apple_listening_history(current_user, min_interval_seconds=0)
    except HTTPException:
        pass
    except Exception:
        pass
    db.commit()
    return AppleMusicConnectOut(connected=True)


@app.post("/users/me/listening", response_model=ListeningUpdateOut)
def update_listening_snapshot(
    body: ListeningUpdateIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    if effective_music_service(current_user) != "apple_music":
        raise HTTPException(
            status_code=422,
            detail="Listening snapshots are only accepted when Apple Music is your preferred service",
        )
    now = datetime.now(timezone.utc)
    snap = body.progress_snapshot_ms
    if snap is None or snap <= 0:
        snap = int(time.time() * 1000)
    current_user.listening_song_title = body.song_title.strip() or "Unknown track"
    current_user.listening_artist_name = body.artist_name.strip() or "Unknown artist"
    current_user.listening_artwork_url = shareable_artwork_url(
        body.artwork_url,
        catalog_song_id=_optional_catalog_str(body.source_track_id),
    )
    current_user.listening_is_playing = body.is_playing
    current_user.listening_progress_ms = body.progress_ms
    current_user.listening_duration_ms = body.duration_ms
    current_user.listening_progress_snapshot_ms = snap
    current_user.listening_updated_at = now
    current_user.listening_source_track_id = _optional_catalog_str(body.source_track_id)
    current_user.listening_isrc = _optional_catalog_str(body.isrc)
    current_user.listening_preview_url = _optional_catalog_str(body.preview_url)
    current_user.listening_album_title = _optional_catalog_str(body.album_title)
    _touch_last_seen(current_user)
    db.commit()
    return ListeningUpdateOut()


@app.post("/users/me/presence")
def touch_presence(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    """Heartbeat while Tap In is open so friends can show an Active now badge."""
    _touch_last_seen(current_user)
    db.commit()
    return {"ok": True}


def _resolve_song_spotify_album_id(
    spotify_album_id: str | None,
    spotify_track_id: str | None,
) -> str:
    album_id = (spotify_album_id or "").strip()
    if album_id:
        return album_id
    track_id = (spotify_track_id or "").strip()
    if not track_id:
        return ""
    try:
        track = spotify_service.get_track(track_id)
    except HTTPException:
        return ""
    return str(track.get("spotify_album_id") or "").strip()


@lru_cache(maxsize=256)
def _cached_album_track_count(album_id: str) -> int:
    return spotify_service.get_album_track_count(album_id)


def _parent_album_title_for_song_review(
    *,
    parent_title: str | None,
    spotify_album_id: str | None,
    spotify_track_id: str | None,
) -> str | None:
    """Omit parent album on singles (albums with only one track)."""
    parent = (parent_title or "").strip() or None
    if not parent:
        return None
    album_id = _resolve_song_spotify_album_id(spotify_album_id, spotify_track_id)
    if not album_id:
        return parent
    try:
        if _cached_album_track_count(album_id) <= 1:
            return None
    except HTTPException:
        return parent
    return parent


def _review_to_out(
    review: Review,
    username: str | None,
    avatar_url: str | None = None,
    *,
    like_count: int = 0,
    comment_count: int = 0,
    viewer_liked: bool = False,
) -> ReviewOut:
    kind = review.review_kind if review.review_kind in ("album", "song") else "album"
    parent_album = review.parent_album_title
    if kind == "song":
        parent_album = _parent_album_title_for_song_review(
            parent_title=parent_album,
            spotify_album_id=review.spotify_album_id,
            spotify_track_id=review.spotify_track_id,
        )
    return ReviewOut(
        id=review.id,
        user_id=review.user_id,
        username=username,
        avatar_url=avatar_url,
        review_kind=kind,
        spotify_album_id=review.spotify_album_id or "",
        spotify_track_id=review.spotify_track_id,
        album_title=review.album_title,
        parent_album_title=parent_album,
        artist_name=review.artist_name,
        image_url=review.image_url,
        release_date=review.release_date or "",
        score=review.score,
        body=review.body,
        created_at=review.created_at,
        like_count=like_count,
        comment_count=comment_count,
        viewer_liked=viewer_liked,
    )


def _reviews_from_rows(enriched: list[dict]) -> list[ReviewOut]:
    return [
        _review_to_out(
            item["review"],
            item["username"],
            item.get("avatar_url"),
            like_count=item["like_count"],
            comment_count=item["comment_count"],
            viewer_liked=item["viewer_liked"],
        )
        for item in enriched
    ]


def _comment_to_out(
    comment,
    username: str | None,
    *,
    is_own: bool,
) -> ReviewCommentOut:
    return ReviewCommentOut(
        id=comment.id,
        review_id=comment.review_id,
        user_id=comment.user_id,
        username=username,
        parent_id=comment.parent_id,
        body=comment.body,
        created_at=comment.created_at,
        updated_at=comment.updated_at,
        is_own=is_own,
    )


@app.post("/reviews", response_model=ReviewOut)
def create_review(
    body: ReviewCreateIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    try:
        score = normalize_review_score(body.score)
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc

    text = body.body.strip()
    if not text:
        raise HTTPException(status_code=422, detail="body cannot be empty")

    image_url = (body.image_url or "").strip() or None
    if body.review_kind == "song":
        track_id = (body.spotify_track_id or "").strip()
        album_id = _resolve_song_spotify_album_id(body.spotify_album_id, track_id)
        parent_album = _parent_album_title_for_song_review(
            parent_title=body.parent_album_title,
            spotify_album_id=album_id,
            spotify_track_id=track_id,
        )
        row = Review(
            user_id=current_user.id,
            review_kind="song",
            spotify_album_id=album_id,
            spotify_track_id=track_id,
            album_title=body.album_title.strip(),
            parent_album_title=parent_album,
            artist_name=body.artist_name.strip(),
            image_url=image_url,
            release_date=(body.release_date or "").strip(),
            score=score,
            body=text,
        )
    else:
        row = Review(
            user_id=current_user.id,
            review_kind="album",
            spotify_album_id=body.spotify_album_id.strip(),
            spotify_track_id=None,
            album_title=body.album_title.strip(),
            parent_album_title=None,
            artist_name=body.artist_name.strip(),
            image_url=image_url,
            release_date=(body.release_date or "").strip(),
            score=score,
            body=text,
        )
    db.add(row)
    db.commit()
    db.refresh(row)
    enriched = enrich_reviews(
        db,
        [(row, current_user.username, current_user.avatar_url)],
        viewer_id=current_user.id,
    )
    return _reviews_from_rows(enriched)[0]


@app.get("/reviews", response_model=list[ReviewOut])
def list_reviews(
    limit: int = 50,
    db: Session = Depends(get_db),
    viewer: User | None = Depends(get_optional_current_user),
):
    """Discovery feed: reviews from all users."""
    cap = max(1, min(limit, 100))
    stmt = (
        select(Review, User.username, User.avatar_url)
        .join(User, User.id == Review.user_id)
        .order_by(Review.created_at.desc())
        .limit(cap)
    )
    rows = db.execute(stmt).all()
    enriched = enrich_reviews(db, rows, viewer_id=viewer.id if viewer else None)
    return _reviews_from_rows(enriched)


@app.get("/reviews/friends", response_model=list[ReviewOut])
def list_friends_reviews(
    current_user: User = Depends(get_current_user),
    limit: int = 50,
    db: Session = Depends(get_db),
):
    """Friends feed: reviews only from accepted friends."""
    cap = max(1, min(limit, 100))
    friends = list_accepted_friends(db, current_user.id)
    friend_ids = [f.id for f in friends]
    if not friend_ids:
        return []
    stmt = (
        select(Review, User.username, User.avatar_url)
        .join(User, User.id == Review.user_id)
        .where(Review.user_id.in_(friend_ids))
        .order_by(Review.created_at.desc())
        .limit(cap)
    )
    rows = db.execute(stmt).all()
    enriched = enrich_reviews(db, rows, viewer_id=current_user.id)
    return _reviews_from_rows(enriched)


@app.get("/reviews/me", response_model=list[ReviewOut])
def list_my_reviews(
    current_user: User = Depends(get_current_user),
    limit: int = 50,
    db: Session = Depends(get_db),
):
    cap = max(1, min(limit, 100))
    rows = db.execute(
        select(Review, User.username, User.avatar_url)
        .join(User, User.id == Review.user_id)
        .where(Review.user_id == current_user.id)
        .order_by(Review.created_at.desc())
        .limit(cap)
    ).all()
    enriched = enrich_reviews(db, rows, viewer_id=current_user.id)
    return _reviews_from_rows(enriched)


@app.post("/reviews/{review_id}/like", response_model=ReviewLikeOut)
def toggle_review_like_endpoint(
    review_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    liked, like_count = toggle_review_like(db, current_user.id, review_id)
    return ReviewLikeOut(review_id=review_id, liked=liked, like_count=like_count)


@app.get("/reviews/{review_id}/comments", response_model=list[ReviewCommentOut])
def list_review_comments_endpoint(
    review_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    rows = list_review_comments(db, review_id, viewer_id=current_user.id)
    return [
        _comment_to_out(item["comment"], item["username"], is_own=item["is_own"])
        for item in rows
    ]


@app.post("/reviews/{review_id}/comments", response_model=ReviewCommentOut)
def create_review_comment_endpoint(
    review_id: int,
    body: ReviewCommentCreateIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    row = create_review_comment(
        db,
        current_user,
        review_id,
        body=body.body,
        parent_id=body.parent_id,
    )
    return _comment_to_out(row, current_user.username, is_own=True)


@app.patch("/reviews/comments/{comment_id}", response_model=ReviewCommentOut)
def update_review_comment_endpoint(
    comment_id: int,
    body: ReviewCommentUpdateIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    row = update_review_comment(db, current_user.id, comment_id, body=body.body)
    return _comment_to_out(row, current_user.username, is_own=True)


@app.delete("/reviews/comments/{comment_id}", status_code=204)
def delete_review_comment_endpoint(
    comment_id: int,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    delete_review_comment(db, current_user.id, comment_id)


# ---------------------------------------------------------------------------
# Spotify search (server-to-server Client Credentials flow)
# ---------------------------------------------------------------------------


def _album_review_stats(db: Session, spotify_album_id: str) -> AlbumStatsOut:
    avg_score, review_count = db.execute(
        select(func.avg(Review.score), func.count())
        .where(Review.spotify_album_id == spotify_album_id)
    ).one()
    count = int(review_count or 0)
    average: float | None = None
    if count > 0 and avg_score is not None:
        average = round(float(avg_score), 1)
    return AlbumStatsOut(average_score=average, review_count=count)


def _batch_album_review_stats(
    db: Session, spotify_album_ids: list[str]
) -> dict[str, AlbumStatsOut]:
    if not spotify_album_ids:
        return {}
    rows = db.execute(
        select(
            Review.spotify_album_id,
            func.avg(Review.score),
            func.count(),
        )
        .where(Review.spotify_album_id.in_(spotify_album_ids))
        .group_by(Review.spotify_album_id)
    ).all()
    out: dict[str, AlbumStatsOut] = {}
    for album_id, avg_score, review_count in rows:
        count = int(review_count or 0)
        average: float | None = None
        if count > 0 and avg_score is not None:
            average = round(float(avg_score), 1)
        out[str(album_id)] = AlbumStatsOut(average_score=average, review_count=count)
    for aid in spotify_album_ids:
        out.setdefault(aid, AlbumStatsOut(average_score=None, review_count=0))
    return out


def _artist_preference_flags(
    db: Session, user_id: uuid.UUID | None, spotify_artist_id: str
) -> tuple[bool, bool]:
    if user_id is None:
        return False, False
    row = db.get(
        UserArtistPreference, (user_id, spotify_artist_id)
    )
    if not row:
        return False, False
    return bool(row.notify_on_release), bool(row.is_favorite)


def _upsert_artist_preference(
    db: Session,
    user: User,
    spotify_artist_id: str,
    *,
    name: str,
    image_url: str | None,
    notify_on_release: bool | None = None,
    is_favorite: bool | None = None,
) -> UserArtistPreference:
    row = db.get(UserArtistPreference, (user.id, spotify_artist_id))
    if row is None:
        now = datetime.now(timezone.utc)
        row = UserArtistPreference(
            user_id=user.id,
            spotify_artist_id=spotify_artist_id,
            artist_name=name.strip() or "Unknown",
            image_url=image_url,
            notify_on_release=bool(notify_on_release),
            is_favorite=bool(is_favorite),
            release_alert_baseline_at=now,
        )
        db.add(row)
    else:
        if name.strip():
            row.artist_name = name.strip()
        if image_url is not None:
            row.image_url = image_url
        if notify_on_release is not None:
            if notify_on_release and not row.notify_on_release:
                row.release_alert_baseline_at = datetime.now(timezone.utc)
            row.notify_on_release = notify_on_release
        if is_favorite is not None:
            row.is_favorite = is_favorite
    if not row.notify_on_release and not row.is_favorite:
        db.delete(row)
        db.commit()
        return row
    db.commit()
    if row in db:
        db.refresh(row)
    return row


def _clear_artist_preference_flag(
    db: Session,
    user: User,
    spotify_artist_id: str,
    *,
    notify_on_release: bool | None = None,
    is_favorite: bool | None = None,
) -> None:
    row = db.get(UserArtistPreference, (user.id, spotify_artist_id))
    if row is None:
        return
    if notify_on_release is not None:
        row.notify_on_release = notify_on_release
    if is_favorite is not None:
        row.is_favorite = is_favorite
    if not row.notify_on_release and not row.is_favorite:
        db.delete(row)
    db.commit()


@app.get("/api/albums/{spotify_id}", response_model=AlbumDetailOut)
def get_album_detail(spotify_id: str, db: Session = Depends(get_db)):
    """Spotify album + tracklist and TapIn review stats for the detail sheet."""
    album = spotify_service.get_album(spotify_id)
    stats = _album_review_stats(db, album["spotify_id"])
    return AlbumDetailOut(**album, stats=stats)


@app.get("/api/tracks/{spotify_id}", response_model=SongOut)
def get_track_detail(spotify_id: str):
    """Spotify track metadata for the song detail / review flow."""
    return spotify_service.get_track(spotify_id)


@app.get("/api/catalog/track-preview", response_model=TrackPreviewOut)
def track_preview(music_source: str, track_id: str):
    """Look up a 30s preview clip for a feed row (Spotify tracks only)."""
    source = (music_source or "").strip().lower()
    tid = (track_id or "").strip()
    if source != "spotify" or not tid:
        return TrackPreviewOut(preview_url=None)
    return TrackPreviewOut(preview_url=spotify_service.get_track_preview_url(tid))


@app.get("/api/search/albums", response_model=list[AlbumOut])
def search_albums(query: str):
    """Proxy Spotify's /v1/search?type=album behind our own server.

    Keeping this server-side means: (a) the client never sees Spotify
    credentials, (b) we can layer rate limiting/caching later without an
    iOS release, and (c) we can mix Spotify results with our own DB.
    """
    return spotify_service.search_albums(query)


@app.get("/api/search/artists", response_model=list[ArtistOut])
def search_artists(query: str):
    """Proxy Spotify's /v1/search?type=artist."""
    return spotify_service.search_artists(query)


@app.get("/api/artists/{spotify_id}", response_model=ArtistDetailOut)
def get_artist_detail(
    spotify_id: str,
    db: Session = Depends(get_db),
    viewer: User | None = Depends(get_optional_current_user),
):
    """Spotify artist metadata, popular albums with TapIn scores."""
    artist = spotify_service.get_artist(spotify_id)
    albums_raw = spotify_service.get_artist_popular_albums(spotify_id)
    album_ids = [a["spotify_id"] for a in albums_raw if a.get("spotify_id")]
    stats_map = _batch_album_review_stats(db, album_ids)
    popular_albums = [
        ArtistAlbumOut(**album, stats=stats_map.get(album["spotify_id"], AlbumStatsOut()))
        for album in albums_raw
    ]
    is_following, is_favorite = _artist_preference_flags(
        db, viewer.id if viewer else None, artist["spotify_id"]
    )
    return ArtistDetailOut(
        **artist,
        popular_albums=popular_albums,
        is_following=is_following,
        is_favorite=is_favorite,
    )


@app.put("/api/artists/{spotify_id}/follow", status_code=204)
def follow_artist(
    spotify_id: str,
    body: ArtistPreferenceIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _upsert_artist_preference(
        db,
        current_user,
        spotify_id.strip(),
        name=body.name,
        image_url=body.image_url,
        notify_on_release=True,
    )


@app.delete("/api/artists/{spotify_id}/follow", status_code=204)
def unfollow_artist(
    spotify_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _clear_artist_preference_flag(
        db,
        current_user,
        spotify_id.strip(),
        notify_on_release=False,
    )


@app.put("/api/artists/{spotify_id}/favorite", status_code=204)
def favorite_artist(
    spotify_id: str,
    body: ArtistPreferenceIn,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _upsert_artist_preference(
        db,
        current_user,
        spotify_id.strip(),
        name=body.name,
        image_url=body.image_url,
        is_favorite=True,
    )


@app.delete("/api/artists/{spotify_id}/favorite", status_code=204)
def unfavorite_artist(
    spotify_id: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    _clear_artist_preference_flag(
        db,
        current_user,
        spotify_id.strip(),
        is_favorite=False,
    )


@app.get("/users/me/favorite-artists", response_model=list[FavoriteArtistOut])
def list_favorite_artists(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    rows = db.execute(
        select(UserArtistPreference)
        .where(
            UserArtistPreference.user_id == current_user.id,
            UserArtistPreference.is_favorite.is_(True),
        )
        .order_by(UserArtistPreference.artist_name.asc())
    ).scalars().all()
    return [
        FavoriteArtistOut(
            spotify_id=r.spotify_artist_id,
            name=r.artist_name,
            image_url=r.image_url,
        )
        for r in rows
    ]


@app.get("/users/me/followed-artists", response_model=list[FavoriteArtistOut])
def list_followed_artists(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    rows = db.execute(
        select(UserArtistPreference)
        .where(
            UserArtistPreference.user_id == current_user.id,
            UserArtistPreference.notify_on_release.is_(True),
        )
        .order_by(UserArtistPreference.artist_name.asc())
    ).scalars().all()
    return [
        FavoriteArtistOut(
            spotify_id=r.spotify_artist_id,
            name=r.artist_name,
            image_url=r.image_url,
        )
        for r in rows
    ]


def _alert_to_out(row: Alert) -> AlertOut:
    return AlertOut(
        id=row.id,
        type=row.type,
        created_at=row.created_at,
        read_at=row.read_at,
        title=row.title,
        body=row.body,
        artwork_url=row.artwork_url,
        actor_user_id=row.actor_user_id,
        actor_username=row.actor_username,
        actor_avatar_url=row.actor_avatar_url,
        review_id=row.review_id,
        comment_id=row.comment_id,
        spotify_artist_id=row.spotify_artist_id,
        spotify_album_id=row.spotify_album_id,
        apple_music_album_id=row.apple_music_album_id,
        release_date=row.release_date,
        spotify_url=row.spotify_url,
        apple_music_url=row.apple_music_url,
    )


@app.get("/users/me/alerts", response_model=list[AlertOut])
def get_my_alerts(
    type: str | None = None,
    unread_only: bool = False,
    limit: int = 50,
    before: datetime | None = None,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    types: list[str] | None = None
    if type:
        types = [t.strip() for t in type.split(",") if t.strip()]
    rows = list_alerts(
        db,
        current_user.id,
        types=types,
        unread_only=unread_only,
        limit=limit,
        before=before,
    )
    return [_alert_to_out(r) for r in rows]


@app.patch("/users/me/alerts/{alert_id}/read", response_model=AlertOut)
def mark_my_alert_read(
    alert_id: uuid.UUID,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    row = mark_alert_read(db, current_user.id, alert_id)
    if row is None:
        raise HTTPException(status_code=404, detail="Alert not found")
    return _alert_to_out(row)


@app.post("/users/me/alerts/read-all", response_model=AlertsReadAllOut)
def mark_my_alerts_read_all(
    body: AlertsReadAllIn | None = None,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
):
    alert_type = body.type if body else None
    count = mark_all_alerts_read(db, current_user.id, alert_type=alert_type)
    return AlertsReadAllOut(marked_read=count)


@app.get("/api/search/songs", response_model=list[SongOut])
def search_songs(query: str):
    """Proxy Spotify's /v1/search?type=track.

    Exposed as "songs" because that's the user-facing term in the app.
    """
    return spotify_service.search_songs(query)


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)
