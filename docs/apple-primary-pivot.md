# Apple-primary catalog pivot

Baseline commit on `main` includes Spotify-first release polling and in-app alerts. Active development continues on **`feat/apple-primary-catalog`**.

## Architecture (target)

- **Apple Music** — catalog search, artist follows, release detection, alert payloads (primary keys).
- **Spotify** — optional enrichment (`spotify_album_id` / URLs on alerts); live feed OAuth unchanged (dev mode: max 5 allowlisted users).
- **Tap In feed** — no change in near term; Apple MusicKit + existing Spotify `/me/player` paths.

## Branch workflow

1. `main` — stable merges; tag pre-pivot baseline if needed.
2. `feat/apple-primary-catalog` — schema migration, poll rewrite, catalog APIs.

## Ops checklist (when deploying)

- [ ] `python -m release_poll_worker` on a cron (e.g. every 30 minutes).
- [ ] `APPLE_MUSIC_*` secrets on the host (`.p8` not in git).
- [ ] Postgres backup before PK / dedupe index migrations.
- [ ] Spotify Developer Dashboard allowlist for beta testers (OAuth cap).

## Env reference

See [`backend/.env.example`](../backend/.env.example) for `RELEASE_POLL_*` and `APPLE_MUSIC_STOREFRONT`.
