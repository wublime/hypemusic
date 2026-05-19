from pathlib import Path

from dotenv import load_dotenv

# Load backend/.env before any module reads os.environ at import time.
load_dotenv(Path(__file__).resolve().parent / ".env")

import os
import re
import time
import uuid
from contextlib import asynccontextmanager
from datetime import datetime, timezone

import httpx
import uvicorn
from fastapi import Depends, FastAPI, Header, HTTPException
from sqlalchemy import select
from sqlalchemy.orm import Session

from apple_music import mint_developer_token
from auth import create_app_jwt, get_current_user, verify_apple_identity_token
from database import Base, engine, ensure_schema, get_db
from models import DropRequest, Friendship, Release, Review, User  # noqa: F401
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
    AlbumOut,
    AppleAuthIn,
    AppleAuthOut,
    AppleMusicConnectIn,
    AppleMusicConnectOut,
    AppleMusicDeveloperTokenOut,
    DevAuthIn,
    ArtistOut,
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
    ReviewCreateIn,
    ReviewOut,
    SongOut,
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
    parse_currently_playing_payload,
    refresh_user_access_token,
)

LISTENING_STALE_SECONDS = 45

# Per ``friend_id`` (``str`` user UUID) fire counts. Solo dev: only your row appears;
# when you add friends, any authenticated user can react to any listed ``user_id``.
NOW_PLAYING_REACTIONS: dict[str, dict[str, int | bool]] = {}


def _reaction_row(friend_id: str) -> dict[str, int | bool]:
    if friend_id not in NOW_PLAYING_REACTIONS:
        NOW_PLAYING_REACTIONS[friend_id] = {"fire_count": 0, "viewer_reacted": False}
    return NOW_PLAYING_REACTIONS[friend_id]


def _utc_timestamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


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


def _feed_from_listening_snapshot(user: User, *, viewer_id: uuid.UUID | None = None) -> list[dict]:
    updated = user.listening_updated_at
    if updated is None:
        return [
            _feed_row(
                user,
                song_title="Nothing playing",
                artist_name="Start a track in Apple Music on this device",
                artwork_url="",
                is_playing=False,
                progress_ms=0,
                duration_ms=0,
                progress_snapshot_ms=int(time.time() * 1000),
                music_source="apple_music",
                viewer_id=viewer_id,
            )
        ]
    now = datetime.now(timezone.utc)
    if updated.tzinfo is None:
        updated = updated.replace(tzinfo=timezone.utc)
    age = (now - updated).total_seconds()
    if age > LISTENING_STALE_SECONDS:
        return [
            _feed_row(
                user,
                song_title="Nothing playing",
                artist_name="Start a track in Apple Music on this device",
                artwork_url="",
                is_playing=False,
                progress_ms=0,
                duration_ms=0,
                progress_snapshot_ms=int(time.time() * 1000),
                music_source="apple_music",
                viewer_id=viewer_id,
            )
        ]

    snap = user.listening_progress_snapshot_ms
    if snap is None or snap <= 0:
        snap = int(time.time() * 1000)

    return [
        _feed_row(
            user,
            song_title=user.listening_song_title or "Unknown track",
            artist_name=user.listening_artist_name or "Unknown artist",
            artwork_url=user.listening_artwork_url or "",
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
        return _feed_from_listening_snapshot(user, viewer_id=viewer_id)
    return _spotify_feed_rows(user, db, viewer_id=viewer_id)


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
    snap = int(parsed.get("progress_snapshot_ms") or 0)
    if snap <= 0:
        snap = int(time.time() * 1000)

    return [
        _feed_row(
            user,
            song_title=str(parsed["song_title"]),
            artist_name=str(parsed["artist_name"]),
            artwork_url=str(parsed["artwork_url"]),
            is_playing=bool(parsed["is_playing"]),
            progress_ms=int(parsed["progress_ms"]),
            duration_ms=int(parsed["duration_ms"]),
            progress_snapshot_ms=snap,
            music_source=str(parsed.get("music_source") or "spotify"),
            source_track_id=parsed.get("source_track_id"),
            isrc=parsed.get("isrc"),
            preview_url=parsed.get("preview_url"),
            album_title=parsed.get("album_title"),
            viewer_id=viewer_id,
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
) -> dict:
    uid = str(user.id)
    handle = _display_handle(user, viewer_id or user.id)
    r = _reaction_row(uid)
    row: dict = {
        "user_id": uid,
        "username": handle,
        "song_title": song_title,
        "artist_name": artist_name,
        "artwork_url": artwork_url,
        "is_playing": is_playing,
        "updated_at": _utc_timestamp(),
        "fire_count": int(r["fire_count"]),
        "viewer_reacted": bool(r["viewer_reacted"]),
    }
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
    return row


@asynccontextmanager
async def lifespan(app: FastAPI):
    Base.metadata.create_all(bind=engine)
    ensure_schema()
    yield


app = FastAPI(lifespan=lifespan)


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


@app.post("/feed/now-playing/{friend_id}/react")
def react_fire(
    friend_id: str,
    current_user: User = Depends(get_current_user),
):
    row = _reaction_row(friend_id)
    was_reacted = bool(row["viewer_reacted"])
    row["viewer_reacted"] = not was_reacted
    if row["viewer_reacted"] and not was_reacted:
        row["fire_count"] = int(row["fire_count"]) + 1
    elif was_reacted and not row["viewer_reacted"]:
        row["fire_count"] = max(0, int(row["fire_count"]) - 1)
    return {
        "fire_count": int(row["fire_count"]),
        "viewer_reacted": bool(row["viewer_reacted"]),
    }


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
    current_user.listening_artwork_url = body.artwork_url
    current_user.listening_is_playing = body.is_playing
    current_user.listening_progress_ms = body.progress_ms
    current_user.listening_duration_ms = body.duration_ms
    current_user.listening_progress_snapshot_ms = snap
    current_user.listening_updated_at = now
    current_user.listening_source_track_id = _optional_catalog_str(body.source_track_id)
    current_user.listening_isrc = _optional_catalog_str(body.isrc)
    current_user.listening_preview_url = _optional_catalog_str(body.preview_url)
    current_user.listening_album_title = _optional_catalog_str(body.album_title)
    db.commit()
    return ListeningUpdateOut()


def _review_to_out(review: Review, username: str | None) -> ReviewOut:
    return ReviewOut(
        id=review.id,
        user_id=review.user_id,
        username=username,
        spotify_album_id=review.spotify_album_id,
        album_title=review.album_title,
        artist_name=review.artist_name,
        image_url=review.image_url,
        release_date=review.release_date or "",
        score=review.score,
        body=review.body,
        created_at=review.created_at,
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
    row = Review(
        user_id=current_user.id,
        spotify_album_id=body.spotify_album_id.strip(),
        album_title=body.album_title.strip(),
        artist_name=body.artist_name.strip(),
        image_url=image_url,
        release_date=(body.release_date or "").strip(),
        score=score,
        body=text,
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return _review_to_out(row, current_user.username)


@app.get("/reviews", response_model=list[ReviewOut])
def list_reviews(
    limit: int = 50,
    db: Session = Depends(get_db),
):
    cap = max(1, min(limit, 100))
    stmt = (
        select(Review, User.username)
        .join(User, User.id == Review.user_id)
        .order_by(Review.created_at.desc())
        .limit(cap)
    )
    rows = db.execute(stmt).all()
    return [_review_to_out(review, username) for review, username in rows]


@app.get("/reviews/me", response_model=list[ReviewOut])
def list_my_reviews(
    current_user: User = Depends(get_current_user),
    limit: int = 50,
    db: Session = Depends(get_db),
):
    cap = max(1, min(limit, 100))
    stmt = (
        select(Review)
        .where(Review.user_id == current_user.id)
        .order_by(Review.created_at.desc())
        .limit(cap)
    )
    rows = db.scalars(stmt).all()
    return [_review_to_out(review, current_user.username) for review in rows]


# ---------------------------------------------------------------------------
# Spotify search (server-to-server Client Credentials flow)
# ---------------------------------------------------------------------------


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


@app.get("/api/search/songs", response_model=list[SongOut])
def search_songs(query: str):
    """Proxy Spotify's /v1/search?type=track.

    Exposed as "songs" because that's the user-facing term in the app.
    """
    return spotify_service.search_songs(query)


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)
