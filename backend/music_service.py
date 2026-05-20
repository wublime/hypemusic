"""Resolve which linked music service powers the Tap In live feed for a user."""

from __future__ import annotations

from typing import Literal, Optional

from models import User

MusicService = Literal["spotify", "apple_music"]


def user_has_spotify(user: User) -> bool:
    return bool(user.spotify_refresh_token)


def user_has_apple_music(user: User) -> bool:
    return bool(user.apple_music_user_token)


def effective_music_service(user: User) -> Optional[MusicService]:
    """Pick feed source: explicit preference when both linked, else the sole link."""
    spotify = user_has_spotify(user)
    apple = user_has_apple_music(user)
    if not spotify and not apple:
        return None
    if spotify and not apple:
        return "spotify"
    if apple and not spotify:
        return "apple_music"
    pref = (user.primary_music_service or "").strip()
    if pref in ("spotify", "apple_music"):
        return pref  # type: ignore[return-value]
    return None


def apply_primary_after_connect(user: User, connected: MusicService) -> None:
    """Auto-set primary when only one service is linked."""
    spotify = user_has_spotify(user)
    apple = user_has_apple_music(user)
    if connected == "spotify":
        spotify = True
    if connected == "apple_music":
        apple = True
    if spotify and not apple:
        user.primary_music_service = "spotify"
    elif apple and not spotify:
        user.primary_music_service = "apple_music"
