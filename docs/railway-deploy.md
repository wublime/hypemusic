# Railway deploy (TapIn FastAPI)

Host the backend so TestFlight / friends-and-family builds can reach a public **HTTPS** API. Local `Info.plist` IPs stay for Mac↔phone debugging only.

## What you pay for (your account)

1. Create a [Railway](https://railway.app) account (GitHub login is fine).
2. Add a payment method when prompted — Hobby is typically ~**$5/mo** minimum usage credit, then metered compute/Postgres on top. Expect roughly **$5–15/mo** for this beta stack.
3. This agent **cannot** create the Railway project, enter a card, or paste secret values for you. You do those steps in the Railway dashboard (and Apple Developer / Spotify dashboards).

## Architecture on Railway

| Service | Role |
|---------|------|
| **Postgres** | Managed plugin — all durable app data |
| **web** (Docker from `backend/`) | FastAPI / uvicorn on `$PORT` |
| **release-poll** (Cron, same image) | `python -m release_poll_worker` every 30 minutes |
| **Volume** on web | Mount at `/data/uploads` so avatars survive redeploys |

Do **not** rely on the container filesystem alone for avatars — it is wiped on each deploy.

## One-time setup (dashboard)

### 1. New project + Postgres

1. **New Project** → **Deploy from GitHub repo** → `wublime/hypemusic` (branch `feat/apple-primary-catalog` or `main` once merged).
2. Add **PostgreSQL** from Railway’s catalog / plugins.
3. Create (or rename) a service for the API. Set **Root Directory** to `backend`.
4. Build should pick up `backend/Dockerfile` + `backend/railway.toml` automatically. If not: Settings → Build → Dockerfile path `Dockerfile` (relative to root directory).

### 2. Volume for avatars

1. On the **web** service → **Volumes** → add a volume.
2. Mount path: `/data/uploads`
3. Set env `UPLOADS_DIR=/data/uploads` (see below).

### 3. Public HTTPS URL

1. On the **web** service → **Settings** → **Networking** → **Generate Domain**.
2. Copy the URL, e.g. `https://tapin-api-production.up.railway.app` (no trailing slash).
3. Confirm: `curl -sS https://YOUR_HOST/health` → `{"status":"ok"}`.

### 4. Cron worker (release alerts + catalog poll)

1. Add a **second** service from the **same** repo / image (Root Directory `backend`).
2. Set it as a **Cron** job with schedule `*/30 * * * *` (every 30 minutes).
3. Start / cron command:

```bash
python -m release_poll_worker
```

4. Share the **same** variables as the web service (especially `DATABASE_URL`, Apple Music keys, `RELEASE_POLL_*`). Easiest: reference variables from the web service / use a shared variable group.

## Environment variables

Set these on the **web** service (and mirror to the cron service). Never commit real values.

### Provided / linked by Railway

| Variable | Notes |
|----------|--------|
| `DATABASE_URL` | Auto-injected when you link Postgres. App normalizes `postgres://` → `postgresql+psycopg://`. |
| `PORT` | Injected automatically; do not hardcode. |
| `RAILWAY_PUBLIC_DOMAIN` | Optional; Railway may set this. |

### You must set manually

| Variable | Where the value comes from | Required |
|----------|----------------------------|----------|
| `JWT_SECRET` | Generate: `python3 -c "import secrets; print(secrets.token_urlsafe(64))"` | Yes |
| `APPLE_AUDIENCE` | iOS bundle ID, e.g. `com.jacobhancock.HypeMusic` | Yes (Sign in with Apple) |
| `GOOGLE_CLIENT_ID` | Google Cloud Console → iOS OAuth client (same as `GoogleClientID` in Info.plist) | If Google sign-in |
| `DEV_AUTH_ENABLED` | Must be `0` or unset in production | Yes |
| `APPLE_MUSIC_TEAM_ID` | Apple Developer → Membership | Yes |
| `APPLE_MUSIC_KEY_ID` | Apple Developer → Keys (MusicKit) | Yes |
| `APPLE_MUSIC_PRIVATE_KEY` | Full contents of your `.p8` file (PEM). Paste into Railway; use real newlines or `\n`. Prefer this over a file path on Railway. | Yes |
| `APPLE_MUSIC_STOREFRONT` | e.g. `us` | Recommended |
| `UPLOADS_DIR` | `/data/uploads` (must match volume mount) | Yes for persistent avatars |
| `RELEASE_POLL_ENABLED` | `1` | Yes |
| `RELEASE_POLL_SOURCE` | `apple` | Yes |
| `RELEASE_WINDOW_DAYS` | `14` (or your preference) | Recommended |
| `SPOTIFY_CATALOG_ENABLED` | `0` | Yes (Apple-primary) |
| `SPOTIFY_ENRICHMENT_ENABLED` | `1` optional | Optional |
| `SPOTIFY_CLIENT_ID` | Spotify Developer Dashboard | If Spotify OAuth |
| `SPOTIFY_CLIENT_SECRET` | Spotify Developer Dashboard | If Spotify OAuth |
| `ADMIN_DROP_REQUEST_SECRET` | Random long string (same generator as JWT) | If using admin drop-request list |

### Local-only (do **not** set on Railway)

| Variable | Why |
|----------|-----|
| `APPLE_MUSIC_PRIVATE_KEY_PATH` | Path to `secrets/*.p8` on your Mac. Use `APPLE_MUSIC_PRIVATE_KEY` on Railway instead. |
| `DEV_AUTH_ENABLED=1` | Simulator bypass — never in production. |

### Pasting the MusicKit `.p8`

In Terminal (on your Mac, from `backend/`):

```bash
# Preview only — do not paste into chat or commit
wc -l secrets/AuthKey_XXXXX.p8
```

In Railway → Variables → `APPLE_MUSIC_PRIVATE_KEY` → paste the entire PEM including:

```text
-----BEGIN PRIVATE KEY-----
...
-----END PRIVATE KEY-----
```

## Connect the iOS app

1. After the Railway domain is live, set `APIBaseURL` in `TapIn/TapIn/Info.plist` to that HTTPS origin, e.g.:

```xml
<key>APIBaseURL</key>
<string>https://YOUR_SERVICE.up.railway.app</string>
```

2. Rebuild / archive for TestFlight (Debug device builds can keep a local IP while developing).
3. Sign in with Apple / Google against production — tokens must match `APPLE_AUDIENCE` / `GOOGLE_CLIENT_ID`.
4. Spotify live feed remains capped at **5 allowlisted** dashboard users; tell other testers to use Apple Music.

Optional later: Xcode build configurations (`Debug` = laptop IP, `Release` = Railway URL) so you do not keep flipping the plist.

## Smoke checklist

- [ ] `GET /health` → 200
- [ ] `GET /releases?scope=popular` → JSON array
- [ ] Sign in with Apple from a device build pointed at Railway
- [ ] Upload an avatar, redeploy web, confirm avatar URL still loads (volume OK)
- [ ] Cron logs: `Poll complete: artists=…`
- [ ] Follow an artist → Home **Following** scope shows upcoming when Apple has a prerelease date

## Persistence map

| Data | Storage |
|------|---------|
| Users, reviews, follows, alerts, catalog cache | Postgres (`DATABASE_URL`) |
| Profile avatars | Files under `UPLOADS_DIR` → Railway **Volume** |
| MusicKit key | Env `APPLE_MUSIC_PRIVATE_KEY` (not disk) |
| Session tokens | Signed with `JWT_SECRET` (stateless) |

## Troubleshooting

| Symptom | Check |
|---------|--------|
| Deploy crash loop | Railway logs; missing `DATABASE_URL` or bad Dockerfile root |
| `503` Apple Music | `APPLE_MUSIC_*` vars; PEM newlines |
| Avatars 404 after redeploy | Volume mount + `UPLOADS_DIR` |
| App timeouts | `APIBaseURL` must be `https://…` with no path suffix; phone on cellular |
| Sign-in fails | `APPLE_AUDIENCE` must equal bundle ID; Google client ID match |

See also [`apple-primary-pivot.md`](./apple-primary-pivot.md) for poll-worker behavior and Apple-primary catalog flags.
