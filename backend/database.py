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
        ]
        for col, col_type in user_columns:
            conn.execute(
                text(f"ALTER TABLE users ADD COLUMN IF NOT EXISTS {col} {col_type}")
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


def get_db():
    """FastAPI dependency that yields a scoped SQLAlchemy session."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
