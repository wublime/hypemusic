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


def get_db():
    """FastAPI dependency that yields a scoped SQLAlchemy session."""
    db = SessionLocal()
    try:
        yield db
    finally:
        db.close()
