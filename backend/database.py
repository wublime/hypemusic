import os

from sqlalchemy import create_engine, text
from sqlalchemy.orm import DeclarativeBase, sessionmaker

DATABASE_URL = os.environ.get(
    "DATABASE_URL",
    "postgresql+psycopg://wub@localhost:5432/tap_in",
)


class Base(DeclarativeBase):
    pass


engine = create_engine(DATABASE_URL, pool_pre_ping=True)
SessionLocal = sessionmaker(autocommit=False, autoflush=False, bind=engine)


def ensure_schema() -> None:
    """Align older DBs with models (create_all does not alter existing tables)."""
    if engine.dialect.name != "postgresql":
        return
    with engine.begin() as conn:
        conn.execute(
            text(
                "ALTER TABLE releases ADD COLUMN IF NOT EXISTS "
                "countdown VARCHAR(128) NOT NULL DEFAULT ''"
            )
        )
        user_columns = [
            ("primary_music_service", "VARCHAR(32)"),
            ("listening_song_title", "VARCHAR(512)"),
            ("listening_artist_name", "VARCHAR(512)"),
            ("listening_artwork_url", "TEXT"),
            ("listening_is_playing", "BOOLEAN"),
            ("listening_progress_ms", "INTEGER"),
            ("listening_duration_ms", "INTEGER"),
            ("listening_progress_snapshot_ms", "BIGINT"),
            ("listening_updated_at", "TIMESTAMPTZ"),
            ("listening_source_track_id", "VARCHAR(128)"),
            ("listening_isrc", "VARCHAR(32)"),
            ("listening_preview_url", "TEXT"),
            ("listening_album_title", "VARCHAR(512)"),
            ("last_seen_at", "TIMESTAMPTZ"),
            ("apple_history_song_title", "VARCHAR(512)"),
            ("apple_history_artist_name", "VARCHAR(512)"),
            ("apple_history_artwork_url", "TEXT"),
            ("apple_history_duration_ms", "INTEGER"),
            ("apple_history_source_track_id", "VARCHAR(128)"),
            ("apple_history_isrc", "VARCHAR(32)"),
            ("apple_history_preview_url", "TEXT"),
            ("apple_history_album_title", "VARCHAR(512)"),
            ("apple_history_synced_at", "TIMESTAMPTZ"),
        ]
        for col, col_type in user_columns:
            conn.execute(
                text(f"ALTER TABLE users ADD COLUMN IF NOT EXISTS {col} {col_type}")
            )
        conn.execute(
            text(
                "ALTER TABLE users ADD COLUMN IF NOT EXISTS "
                "google_user_id VARCHAR(255)"
            )
        )
        conn.execute(
            text(
                "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_google_user_id "
                "ON users (google_user_id) WHERE google_user_id IS NOT NULL"
            )
        )
        conn.execute(
            text("ALTER TABLE users ALTER COLUMN apple_user_id DROP NOT NULL")
        )
        # Epoch-ms timestamps exceed INTEGER; widen columns created before BIGINT.
        conn.execute(
            text(
                "ALTER TABLE users "
                "ALTER COLUMN listening_progress_snapshot_ms TYPE BIGINT "
                "USING listening_progress_snapshot_ms::BIGINT"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS reviews (
                    id SERIAL PRIMARY KEY,
                    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    spotify_album_id VARCHAR(128) NOT NULL,
                    album_title VARCHAR(512) NOT NULL,
                    artist_name VARCHAR(512) NOT NULL,
                    image_url TEXT,
                    release_date VARCHAR(32) NOT NULL DEFAULT '',
                    score DOUBLE PRECISION NOT NULL,
                    body TEXT NOT NULL,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_reviews_user_id ON reviews (user_id)"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_reviews_created_at ON reviews (created_at DESC)"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_reviews_spotify_album_id "
                "ON reviews (spotify_album_id)"
            )
        )
        review_columns = [
            ("review_kind", "VARCHAR(16) NOT NULL DEFAULT 'album'"),
            ("spotify_track_id", "VARCHAR(128)"),
            ("parent_album_title", "VARCHAR(512)"),
        ]
        for col, col_type in review_columns:
            conn.execute(
                text(f"ALTER TABLE reviews ADD COLUMN IF NOT EXISTS {col} {col_type}")
            )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_reviews_spotify_track_id "
                "ON reviews (spotify_track_id) WHERE spotify_track_id IS NOT NULL"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS friendships (
                    id SERIAL PRIMARY KEY,
                    requester_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    addressee_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    status VARCHAR(32) NOT NULL DEFAULT 'pending',
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    CONSTRAINT uq_friendships_requester_addressee UNIQUE (requester_id, addressee_id)
                )
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_friendships_requester_id "
                "ON friendships (requester_id)"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_friendships_addressee_id "
                "ON friendships (addressee_id)"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_friendships_status ON friendships (status)"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS review_likes (
                    id SERIAL PRIMARY KEY,
                    review_id INTEGER NOT NULL REFERENCES reviews(id) ON DELETE CASCADE,
                    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    CONSTRAINT uq_review_likes_review_user UNIQUE (review_id, user_id)
                )
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_review_likes_review_id "
                "ON review_likes (review_id)"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS review_comments (
                    id SERIAL PRIMARY KEY,
                    review_id INTEGER NOT NULL REFERENCES reviews(id) ON DELETE CASCADE,
                    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    parent_id INTEGER REFERENCES review_comments(id) ON DELETE CASCADE,
                    body TEXT NOT NULL,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_review_comments_review_id "
                "ON review_comments (review_id)"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_review_comments_parent_id "
                "ON review_comments (parent_id)"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS user_artist_preferences (
                    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    spotify_artist_id VARCHAR(128) NOT NULL,
                    artist_name VARCHAR(512) NOT NULL,
                    image_url TEXT,
                    notify_on_release BOOLEAN NOT NULL DEFAULT FALSE,
                    is_favorite BOOLEAN NOT NULL DEFAULT FALSE,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    PRIMARY KEY (user_id, spotify_artist_id)
                )
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_user_artist_prefs_artist_id "
                "ON user_artist_preferences (spotify_artist_id)"
            )
        )
        conn.execute(
            text(
                "ALTER TABLE user_artist_preferences "
                "ADD COLUMN IF NOT EXISTS release_alert_baseline_at "
                "TIMESTAMPTZ NOT NULL DEFAULT NOW()"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS catalog_releases (
                    spotify_album_id VARCHAR(128) PRIMARY KEY,
                    spotify_artist_id VARCHAR(128) NOT NULL,
                    artist_name VARCHAR(512) NOT NULL,
                    release_title VARCHAR(512) NOT NULL,
                    release_date DATE,
                    album_type VARCHAR(32) NOT NULL DEFAULT 'album',
                    artwork_url TEXT,
                    apple_music_album_id VARCHAR(128),
                    spotify_url TEXT,
                    apple_music_url TEXT,
                    first_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_catalog_releases_artist_id "
                "ON catalog_releases (spotify_artist_id)"
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS artist_poll_states (
                    spotify_artist_id VARCHAR(128) PRIMARY KEY,
                    baseline_completed_at TIMESTAMPTZ,
                    last_polled_at TIMESTAMPTZ,
                    consecutive_failures INTEGER NOT NULL DEFAULT 0
                )
                """
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS artist_catalog_links (
                    spotify_artist_id VARCHAR(128) PRIMARY KEY,
                    apple_music_artist_id VARCHAR(128) NOT NULL,
                    resolved_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
                )
                """
            )
        )
        conn.execute(
            text(
                """
                CREATE TABLE IF NOT EXISTS alerts (
                    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
                    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
                    type VARCHAR(32) NOT NULL,
                    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
                    read_at TIMESTAMPTZ,
                    title VARCHAR(512) NOT NULL,
                    body TEXT NOT NULL DEFAULT '',
                    artwork_url TEXT,
                    actor_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
                    actor_username VARCHAR(20),
                    actor_avatar_url TEXT,
                    review_id INTEGER REFERENCES reviews(id) ON DELETE CASCADE,
                    comment_id INTEGER REFERENCES review_comments(id) ON DELETE CASCADE,
                    spotify_artist_id VARCHAR(128),
                    spotify_album_id VARCHAR(128),
                    apple_music_album_id VARCHAR(128),
                    release_date DATE,
                    spotify_url TEXT,
                    apple_music_url TEXT
                )
                """
            )
        )
        conn.execute(
            text(
                """
                CREATE UNIQUE INDEX IF NOT EXISTS uq_alerts_user_release
                ON alerts (user_id, spotify_album_id)
                WHERE type = 'artist_release' AND spotify_album_id IS NOT NULL
                """
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_alerts_user_created "
                "ON alerts (user_id, created_at DESC)"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_alerts_user_unread "
                "ON alerts (user_id) WHERE read_at IS NULL"
            )
        )
        conn.execute(
            text(
                "CREATE INDEX IF NOT EXISTS ix_alerts_user_type_created "
                "ON alerts (user_id, type, created_at DESC)"
            )
        )


def get_db():
    """FastAPI dependency that yields a scoped SQLAlchemy session."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
