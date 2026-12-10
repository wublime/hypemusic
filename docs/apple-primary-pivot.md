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

Full Railway walkthrough (account, variables, volume, iOS `APIBaseURL`): [`railway-deploy.md`](./railway-deploy.md).

- [ ] `APPLE_MUSIC_*` secrets on the host — prefer `APPLE_MUSIC_PRIVATE_KEY` (PEM in env) on Railway; local may use `.p8` via `APPLE_MUSIC_PRIVATE_KEY_PATH` (never commit the key).
- [ ] `RELEASE_POLL_SOURCE=apple` and `RELEASE_POLL_ENABLED=1` in production env.
- [ ] Cron (Railway Cron service or systemd) runs `python -m release_poll_worker` every **30 minutes**.
- [ ] Avatar volume: `UPLOADS_DIR` on durable storage (Railway Volume at `/data/uploads`).
- [ ] Postgres backup before PK / dedupe index migrations (one-time).
- [ ] Spotify Developer Dashboard allowlist for beta testers (OAuth cap for feed).
- [ ] `SPOTIFY_CATALOG_ENABLED=0` so search/artist APIs use Apple only.
- [ ] `DEV_AUTH_ENABLED=0` (or unset) in production.

### Cron example

From the machine that can reach Postgres and Apple’s API:

```bash
# crontab -e
*/30 * * * * cd /path/to/work/backend && set -a && source .env && set +a && .venv/bin/python -m release_poll_worker >> /var/log/tapin-release-poll.log 2>&1
```

Manual run (local or staging):

```bash
cd backend && source .venv/bin/activate
set -a; source .env; set +a
python -m release_poll_worker
```

Expected log line when healthy:

```text
Poll complete: artists=N new_releases=0 alerts=0 errors=0
```

(`new_releases` / `alerts` are often 0 after the first baseline poll per artist.)

## End-to-end test (release alerts)

1. **Backend** — uvicorn running with valid `APPLE_MUSIC_*` and `DATABASE_URL`.
2. **iOS** — sign in, open an artist (Apple catalog id), tap **Follow** (release alerts).
3. **Verify DB** — `user_artist_preferences` has `notify_on_release = true` and a real `apple_music_artist_id` (not a 22-char Spotify placeholder).
4. **Run worker once** — `python -m release_poll_worker`. First run per artist sets **baseline** (no alerts for existing catalog).
5. **Simulate a new drop** (staging only) — temporarily delete that artist’s row in `artist_poll_states` and one recent `catalog_releases` row, or follow a smaller artist about to release; run the worker again within `RELEASE_WINDOW_DAYS`.
6. **App** — Alerts tab → **Drops** should show `artist_release` with artwork and title.

If step 4 logs `No artists to poll`, no one has `notify_on_release` follows in that database.

## Env reference

See [`backend/.env.example`](../backend/.env.example) for `RELEASE_POLL_*`, `RELEASE_POLL_SOURCE=apple`, `SPOTIFY_CATALOG_ENABLED`, and `APPLE_MUSIC_STOREFRONT`.

| Variable | Typical prod value |
|----------|-------------------|
| `RELEASE_POLL_SOURCE` | `apple` |
| `RELEASE_POLL_ENABLED` | `1` |
| `RELEASE_WINDOW_DAYS` | `14` |
| `SPOTIFY_CATALOG_ENABLED` | `0` |
| `SPOTIFY_ENRICHMENT_ENABLED` | `1` (optional Spotify links on alerts) |

## Legacy DB migration

Only if upgrading an old database with Spotify-keyed follows:

```bash
cd backend && source .venv/bin/activate
python -m scripts.backfill_apple_artist_ids
```

New follows created in the app already store Apple artist ids; skip backfill on fresh installs.

## Release poll behavior (aligned with UI)

The worker uses the same discography pipeline as the artist page:

- **Full albums only** — singles excluded from polling.
- **Deduped** — one row per artist + title (explicit preferred over clean).
- **Baseline** — first poll per artist records existing releases without alerting.

## DROPPING SOON carousel

`GET /releases` (auth optional), query `scope`:

- **`following`** — only upcoming albums for artists the user follows (`notify_on_release`).
- **`popular`** — trending upcoming from a seed list of popular Apple artists (`UPCOMING_TRENDING_LIMIT`, default 8).
- **`auto`** (default) — followed when available, else trending.
- **Last resort** (not for `following`) — curated `releases` table if Apple/catalog has nothing in-window.

iOS Home uses a compact **Popular / Following** toggle bound to `scope`.

Alerts still fire only for releases dated **today or earlier**; future dates feed the carousel, not push alerts.

### Test (Westside Gunn / any prerelease)

1. Sign in as the test user and **Follow** the artist (release alerts).
2. Open Home (or pull to refresh) so `GET /releases` runs with the session token.
3. Backend syncs that artist’s Apple discography and returns albums with `releaseDate` from today through the window.
4. Card badge uses on-device countdown from `release_date`.
