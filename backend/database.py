import os

from sqlalchemy import create_engine, text
from sqlalchemy.orm import DeclarativeBase, sessionmaker


def _normalize_database_url(url: str) -> str:
    """Accept Railway/Heroku-style URLs and force the psycopg driver.

    Providers often inject ``postgres://`` or ``postgresql://``. SQLAlchemy 2
    with ``psycopg`` (v3) needs ``postgresql+psycopg://``.
    """
    raw = (url or "").strip()
    if not raw:
        return raw
    if raw.startswith("postgres://"):
        raw = "postgresql://" + raw[len("postgres://") :]
    if raw.startswith("postgresql://") and "+psycopg" not in raw.split("://", 1)[0]:
        raw = "postgresql+psycopg://" + raw[len("postgresql://") :]
    return raw


DATABASE_URL = _normalize_database_url(
    os.environ.get(
        "DATABASE_URL",
        "postgresql+psycopg://wub@localhost:5432/tap_in",
    )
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
        _migrate_apple_primary_schema(conn)


def _migrate_apple_primary_schema(conn) -> None:
    """Expand-contract migration to Apple-primary catalog keys."""
    pk_col = conn.execute(
        text(
            """
            SELECT kcu.column_name
            FROM information_schema.table_constraints tc
            JOIN information_schema.key_column_usage kcu
              ON tc.constraint_name = kcu.constraint_name
             AND tc.table_schema = kcu.table_schema
            WHERE tc.table_schema = 'public'
              AND tc.table_name = 'catalog_releases'
              AND tc.constraint_type = 'PRIMARY KEY'
            LIMIT 1
            """
        )
    ).scalar()
    if pk_col == "apple_music_album_id":
        return

    # --- reviews: dual-key columns ---
    conn.execute(
        text(
            "ALTER TABLE reviews ADD COLUMN IF NOT EXISTS "
            "apple_music_album_id VARCHAR(128)"
        )
    )
    conn.execute(
        text(
            "ALTER TABLE reviews ADD COLUMN IF NOT EXISTS "
            "apple_music_track_id VARCHAR(128)"
        )
    )
    conn.execute(
        text(
            "ALTER TABLE reviews ALTER COLUMN spotify_album_id DROP NOT NULL"
        )
    )
    conn.execute(
        text(
            "CREATE INDEX IF NOT EXISTS ix_reviews_apple_music_album_id "
            "ON reviews (apple_music_album_id) "
            "WHERE apple_music_album_id IS NOT NULL"
        )
    )

    # --- alerts: apple dedupe index ---
    conn.execute(
        text(
            "ALTER TABLE alerts ADD COLUMN IF NOT EXISTS "
            "apple_music_artist_id VARCHAR(128)"
        )
    )
    conn.execute(
        text(
            """
            CREATE UNIQUE INDEX IF NOT EXISTS uq_alerts_user_apple_release
            ON alerts (user_id, apple_music_album_id)
            WHERE type = 'artist_release' AND apple_music_album_id IS NOT NULL
            """
        )
    )

    # --- user_artist_preferences: apple PK ---
    conn.execute(
        text(
            "ALTER TABLE user_artist_preferences "
            "ADD COLUMN IF NOT EXISTS apple_music_artist_id VARCHAR(128)"
        )
    )
    conn.execute(
        text(
            """
            UPDATE user_artist_preferences p
            SET apple_music_artist_id = l.apple_music_artist_id
            FROM artist_catalog_links l
            WHERE p.apple_music_artist_id IS NULL
              AND p.spotify_artist_id = l.spotify_artist_id
            """
        )
    )
    # Legacy rows: use Spotify id as placeholder until backfill script runs.
    conn.execute(
        text(
            """
            UPDATE user_artist_preferences
            SET apple_music_artist_id = spotify_artist_id
            WHERE apple_music_artist_id IS NULL
              AND spotify_artist_id IS NOT NULL
            """
        )
    )
    conn.execute(
        text(
            """
            DO $$
            BEGIN
              IF EXISTS (
                SELECT 1 FROM pg_constraint
                WHERE conname = 'user_artist_preferences_pkey'
              ) THEN
                ALTER TABLE user_artist_preferences
                DROP CONSTRAINT user_artist_preferences_pkey;
              END IF;
            END $$;
            """
        )
    )
    conn.execute(
        text(
            "ALTER TABLE user_artist_preferences "
            "ALTER COLUMN spotify_artist_id DROP NOT NULL"
        )
    )
    conn.execute(
        text(
            """
            DELETE FROM user_artist_preferences
            WHERE apple_music_artist_id IS NULL OR apple_music_artist_id = ''
            """
        )
    )
    conn.execute(
        text(
            """
            DO $$
            BEGIN
              IF NOT EXISTS (
                SELECT 1 FROM pg_constraint
                WHERE conname = 'user_artist_preferences_pkey'
              ) THEN
                ALTER TABLE user_artist_preferences
                ADD PRIMARY KEY (user_id, apple_music_artist_id);
              END IF;
            END $$;
            """
        )
    )
    conn.execute(
        text(
            "CREATE INDEX IF NOT EXISTS ix_user_artist_prefs_apple_artist_id "
            "ON user_artist_preferences (apple_music_artist_id)"
        )
    )

    # --- artist_catalog_links: apple PK ---
    conn.execute(
        text(
            """
            CREATE TABLE IF NOT EXISTS artist_catalog_links_v2 (
                apple_music_artist_id VARCHAR(128) PRIMARY KEY,
                spotify_artist_id VARCHAR(128),
                resolved_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
            )
            """
        )
    )
    conn.execute(
        text(
            """
            INSERT INTO artist_catalog_links_v2 (
                apple_music_artist_id, spotify_artist_id, resolved_at
            )
            SELECT apple_music_artist_id, spotify_artist_id, resolved_at
            FROM artist_catalog_links
            ON CONFLICT (apple_music_artist_id) DO NOTHING
            """
        )
    )
    conn.execute(text("DROP TABLE IF EXISTS artist_catalog_links"))
    conn.execute(
        text("ALTER TABLE artist_catalog_links_v2 RENAME TO artist_catalog_links")
    )
    conn.execute(
        text(
            "CREATE INDEX IF NOT EXISTS ix_artist_catalog_links_spotify "
            "ON artist_catalog_links (spotify_artist_id) "
            "WHERE spotify_artist_id IS NOT NULL"
        )
    )

    # --- artist_poll_states: apple PK ---
    conn.execute(
        text(
            """
            CREATE TABLE IF NOT EXISTS artist_poll_states_v2 (
                apple_music_artist_id VARCHAR(128) PRIMARY KEY,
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
            INSERT INTO artist_poll_states_v2 (
                apple_music_artist_id,
                baseline_completed_at,
                last_polled_at,
                consecutive_failures
            )
            SELECT
                COALESCE(l.apple_music_artist_id, s.spotify_artist_id),
                s.baseline_completed_at,
                s.last_polled_at,
                s.consecutive_failures
            FROM artist_poll_states s
            LEFT JOIN artist_catalog_links l
              ON l.spotify_artist_id = s.spotify_artist_id
            WHERE COALESCE(l.apple_music_artist_id, s.spotify_artist_id) IS NOT NULL
            ON CONFLICT (apple_music_artist_id) DO NOTHING
            """
        )
    )
    conn.execute(text("DROP TABLE IF EXISTS artist_poll_states"))
    conn.execute(
        text("ALTER TABLE artist_poll_states_v2 RENAME TO artist_poll_states")
    )

    # --- catalog_releases: apple PK ---
    conn.execute(
        text(
            """
            CREATE TABLE IF NOT EXISTS catalog_releases_v2 (
                apple_music_album_id VARCHAR(128) PRIMARY KEY,
                apple_music_artist_id VARCHAR(128) NOT NULL,
                artist_name VARCHAR(512) NOT NULL,
                release_title VARCHAR(512) NOT NULL,
                release_date DATE,
                album_type VARCHAR(32) NOT NULL DEFAULT 'album',
                artwork_url TEXT,
                upc VARCHAR(32),
                spotify_album_id VARCHAR(128),
                spotify_artist_id VARCHAR(128),
                spotify_url TEXT,
                apple_music_url TEXT,
                first_seen_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
            )
            """
        )
    )
    conn.execute(
        text(
            """
            INSERT INTO catalog_releases_v2 (
                apple_music_album_id,
                apple_music_artist_id,
                artist_name,
                release_title,
                release_date,
                album_type,
                artwork_url,
                upc,
                spotify_album_id,
                spotify_artist_id,
                spotify_url,
                apple_music_url,
                first_seen_at
            )
            SELECT
                COALESCE(c.apple_music_album_id, c.spotify_album_id),
                COALESCE(c.spotify_artist_id, ''),
                c.artist_name,
                c.release_title,
                c.release_date,
                c.album_type,
                c.artwork_url,
                NULL,
                c.spotify_album_id,
                c.spotify_artist_id,
                c.spotify_url,
                c.apple_music_url,
                c.first_seen_at
            FROM catalog_releases c
            WHERE COALESCE(c.apple_music_album_id, c.spotify_album_id) IS NOT NULL
            ON CONFLICT (apple_music_album_id) DO NOTHING
            """
        )
    )
    conn.execute(text("DROP TABLE IF EXISTS catalog_releases"))
    conn.execute(
        text("ALTER TABLE catalog_releases_v2 RENAME TO catalog_releases")
    )
    conn.execute(
        text(
            "CREATE INDEX IF NOT EXISTS ix_catalog_releases_apple_artist_id "
            "ON catalog_releases (apple_music_artist_id)"
        )
    )
    conn.execute(
        text(
            "CREATE INDEX IF NOT EXISTS ix_catalog_releases_spotify_album_id "
            "ON catalog_releases (spotify_album_id) "
            "WHERE spotify_album_id IS NOT NULL"
        )
    )


def get_db():
    """FastAPI dependency that yields a scoped SQLAlchemy session."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
