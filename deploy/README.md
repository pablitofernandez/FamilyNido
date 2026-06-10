# Deployment

Two compose files live here, for two distinct scenarios:

| File | Purpose |
|---|---|
| `docker-compose.prod.yml` | Pulls pre-built images from GHCR. This is what runs on the home server. |
| `docker-compose.dev.yml` | Dev stack with Postgres only — auth runs on local credentials. |

Images are built by `.github/workflows/build-and-push.yml` and
`release.yml`, and published to:

- `ghcr.io/<GHCR_OWNER>/familynido-api:<tag>`
- `ghcr.io/<GHCR_OWNER>/familynido-web:<tag>`

Tags produced:

| Trigger | Tag(s) | Meaning |
|---|---|---|
| SemVer tag (`v0.1.0`) pushed | `0.1.0` + `0.1` + `latest` | Stable, released. **Use these in prod.** |
| Push to `main` | `main` + immutable `sha-<shortsha>` | Bleeding-edge dev build |
| Pull request | `pr-<number>` (overwritten per push) | Preview of an in-review change |

Pick the channel via the `IMAGE_TAG` env var (default `latest`).
The right default for a home server is `latest` — it follows tagged
releases, never moves under your feet unless a new release is cut. See
*Updating*, *Trying a PR build* and *Rolling back* below.

## Environment variables

All FamilyNido env vars use a `FAMILYNIDO_` prefix. This prevents
collisions when FamilyNido runs alongside other services in the same
docker-compose project — a `POSTGRES_PASSWORD` from another stack won't
leak into FamilyNido's database.

The template is `deploy/.env.example`. Copy it to `.env` and fill in
your values:

```bash
cp deploy/.env.example .env
# Edit .env with your values
```

For multi-service deployments, you can rename it to `.familynido.env`
and pass it explicitly so docker-compose doesn't pick up other services'
`.env` files:

```bash
docker compose --env-file .familynido.env -f docker-compose.prod.yml up -d
```

## First-time server setup

Prerequisites on the server (Ubuntu, Docker, and either Traefik or
nginx-proxy on an external Docker network).

1. **Create a Personal Access Token** on GitHub with scope `read:packages`.
   GHCR is private for private repos, so the server needs to authenticate.

2. **Log in to GHCR on the server** (one-time, the credentials are cached
   in `~/.docker/config.json`):

   ```bash
   echo <PAT> | docker login ghcr.io -u <github-username> --password-stdin
   ```

3. **Prepare the deploy folder** (e.g. `/opt/familynido/`):

   ```bash
   sudo mkdir -p /opt/familynido
   sudo chown $USER:$USER /opt/familynido
   cd /opt/familynido
   ```

   Copy `deploy/docker-compose.prod.yml` and `deploy/.env.example` from
   this repo into that folder, rename the example to `.env`, and fill it in
   with your values. **OIDC is optional** — see the box below.

4. **Pull and start**:

   ```bash
   docker compose -f docker-compose.prod.yml pull
   docker compose -f docker-compose.prod.yml up -d
   ```

5. Your reverse proxy picks the service up via the labels and serves it at
   the hostname you configured once the TLS cert is issued.

6. **Create the first admin.** The first time you load the site in a
   browser you'll be routed to `/setup` — a one-page form that collects
   the family name + timezone + your admin email + a password, creates
   the family and your account in one shot, and logs you straight in.
   No SQL, no OIDC needed. Once you're in, invite the rest of the family
   from **Nido → Añadir miembro**.

> **OIDC client id.** The default `FAMILYNIDO_OIDC_CLIENT_ID` is `familynido`.
> If you use PocketID or another upstream IdP, create a client with that id
> (or change the value here to match what your IdP exposes).

## Configuring ports and hostnames

The following vars in your `.env` file control how the containers discover
each other and which ports they bind to. All have sensible defaults so you
only need to set them if your setup differs.

| Variable | Default | Purpose |
|---|---|---|
| `FAMILYNIDO_DB_HOST` | `db` | Hostname the API uses to reach PostgreSQL |
| `FAMILYNIDO_DB_PORT` | `5432` | Port PostgreSQL listens on |
| `FAMILYNIDO_API_HOST` | `api` | Hostname nginx uses to reach the API |
| `FAMILYNIDO_API_PORT` | `8080` | Port the API (Kestrel) listens on inside its container |
| `FAMILYNIDO_WEB_PORT` | `8080` | Port nginx listens on inside the web container |

**Changing the API port example.** If port 8080 is already taken by another
service on your proxy network, set `FAMILYNIDO_API_PORT=9090` and
`FAMILYNIDO_WEB_PORT=9090`. The nginx template and both healthchecks will
pick up the new port automatically.

**External database example.** If your PostgreSQL runs on the host machine
rather than in Docker, set `FAMILYNIDO_DB_HOST=host.docker.internal` (or
the host's LAN IP) and `FAMILYNIDO_DB_PORT=5432`. Remove the `db` service
and the `depends_on` block from the compose file.

## Reverse proxy setup

FamilyNido supports **Traefik** (default) and **nginx-proxy**
(`nginxproxy/nginx-proxy`) out of the box. Both sets of labels coexist on
the web container — each proxy ignores the other's labels.

### Traefik (default)

Set these in your `.env`:

```env
FAMILYNIDO_PROXY_NETWORK=traefik
FAMILYNIDO_TRAEFIK_HOST=familia.example.com
FAMILYNIDO_TRAEFIK_ROUTER_NAME=familynido
FAMILYNIDO_TRAEFIK_TLS_RESOLVER=letsencrypt
```

The `FAMILYNIDO_PROXY_NETWORK` must match the Docker network your Traefik
container is on. Create it if it doesn't exist:

```bash
docker network create traefik
```

### nginx-proxy

Set these in your `.env`:

```env
FAMILYNIDO_PROXY_NETWORK=nginx-proxy
FAMILYNIDO_VIRTUAL_HOST=familia.example.com
FAMILYNIDO_VIRTUAL_PORT=8080
```

Make sure your nginx-proxy container is on a network named `nginx-proxy`:

```bash
docker network create nginx-proxy
```

The `VIRTUAL_HOST` and `VIRTUAL_PORT` labels on the web container tell
nginx-proxy where to route traffic. The Traefik labels are harmless and
can be left in place (or removed if you prefer a cleaner `docker inspect`).

## Running alongside other services

FamilyNido's env vars are namespaced with `FAMILYNIDO_` so they don't
collide with other services in the same docker-compose project. To
integrate FamilyNido into your existing docker-compose file:

1. Copy the three services (`db`, `api`, `web`), the three named volumes,
   and the two networks from `docker-compose.prod.yml` into your compose
   file.

2. Create a `.familynido.env` file from `deploy/.env.example` and fill in
   your FamilyNido-specific values.

3. Launch with:

   ```bash
   docker compose --env-file .familynido.env up -d
   ```

   The `--env-file` flag keeps FamilyNido's vars in their own file so your
   main `.env` stays clean.

If your other services already use port 8080 or hostnames like `db`/`api`,
change them via the [port and hostname vars](#configuring-ports-and-hostnames).

## Google Calendar credentials

The calendar module mirrors events from Google Calendar (read-only). The
backend needs an OAuth client to drive the consent flow:

1. Create a project at https://console.cloud.google.com and enable the
   **Google Calendar API**.
2. In **APIs & Services → OAuth consent screen**, configure an external app
   and add the scope `https://www.googleapis.com/auth/calendar.readonly`.
   Point the privacy/terms URLs at the pages your deployment serves under
   `/legal/privacidad.html` and `/legal/condiciones.html`. Both live in
   `web/familynido-web/public/legal/` in the repo and are deployed
   automatically with the web image.
3. In **APIs & Services → Credentials**, create an **OAuth 2.0 Client ID** of
   type *Web application*. Set the authorized redirect URI to exactly
   `https://<your-host>/api/calendar/google/callback`.
4. Copy the client id and secret into `.env`:

   ```env
   FAMILYNIDO_GOOGLE_CLIENT_ID=...
   FAMILYNIDO_GOOGLE_CLIENT_SECRET=...
   FAMILYNIDO_GOOGLE_OAUTH_REDIRECT_URI=https://<your-host>/api/calendar/google/callback
   ```

5. Restart the API container so the new env vars are picked up:

   ```bash
   docker compose -f docker-compose.prod.yml up -d --force-recreate api
   ```

The callback path is already proxied by the existing `/api/` block in
the nginx config, so no extra reverse-proxy config is needed.

## Updating to the latest release

Default deploy follows `latest`, which moves only when a new SemVer
release is cut (see [CHANGELOG.md](../CHANGELOG.md) for what each
release contains). Updates are a manual pull:

```bash
cd /opt/familynido
docker compose -f docker-compose.prod.yml pull
docker compose -f docker-compose.prod.yml up -d
```

To pin to an exact version instead of following `latest`, set
`IMAGE_TAG=0.1.0` (or any minor channel like `0.1`) in `.env`.

### Tracking `main` between releases

If you want to deploy unreleased work from the main branch — typically
because a PR you care about just merged and you don't want to wait for
the next release — switch the channel:

```bash
IMAGE_TAG=main docker compose -f docker-compose.prod.yml pull
IMAGE_TAG=main docker compose -f docker-compose.prod.yml up -d
```

Snap back to released versions by re-running without `IMAGE_TAG`.

## Trying a PR build before merging

Every pull request also publishes a build to GHCR under the tag
`pr-<number>` (overwritten on each push to the PR branch, so it always
reflects the latest commit). To run that build on this server:

```bash
cd /opt/familynido
IMAGE_TAG=pr-14 docker compose -f docker-compose.prod.yml pull
IMAGE_TAG=pr-14 docker compose -f docker-compose.prod.yml up -d
```

Set `IMAGE_TAG` persistently by uncommenting it in `.env` if you want to
sit on a PR build for a while; otherwise the inline form is enough — when
you're done testing, run the regular `pull` + `up -d` without `IMAGE_TAG`
to snap back to `latest`.

> **Cleanup is automatic.** When the PR closes (merged or not), the
> `Clean up PR images` workflow drops the `pr-N` tag from both packages.
> If you need to remove a tag while the PR is still open (e.g. to free
> the name for a force-push), delete it manually from
> `https://github.com/<owner>?tab=packages` → *familynido-api* / *-web*
> → Versions → *pr-N* → Delete.
>
> The auto-cleanup relies on the `GHCR_DELETE_TOKEN` repo secret — a
> classic PAT with `read:packages` + `delete:packages` scope. The
> default `GITHUB_TOKEN` cannot delete container versions on its own.

## Rolling back

For released versions, the cleanest rollback is to pin to the previous
SemVer tag (immutable, won't move):

```bash
cd /opt/familynido
IMAGE_TAG=0.0.9 docker compose -f docker-compose.prod.yml pull
IMAGE_TAG=0.0.9 docker compose -f docker-compose.prod.yml up -d
```

For an unreleased commit, pin to its short SHA — those tags are
immutable too:

```bash
IMAGE_TAG=sha-a57d52e docker compose -f docker-compose.prod.yml pull
IMAGE_TAG=sha-a57d52e docker compose -f docker-compose.prod.yml up -d
```

When you're ready to come back to the regular release stream, drop
`IMAGE_TAG` and re-run the pull + up.

## Database migrations

Not yet automated. After a deploy that includes a new EF migration, run
them manually from the repo on the dev machine pointed at the prod DB, or
(TODO) add `db.Database.Migrate()` to `Program.cs` gated by config.

## Migration from v0.1.x

Starting with the next release, all env vars use a `FAMILYNIDO_` prefix.
If you're upgrading from an older version, rename the following vars in
your `.env` file:

| Old name | New name |
|---|---|
| `PUID` | `FAMILYNIDO_PUID` |
| `PGID` | `FAMILYNIDO_PGID` |
| `POSTGRES_DB` | `FAMILYNIDO_POSTGRES_DB` |
| `POSTGRES_USER` | `FAMILYNIDO_POSTGRES_USER` |
| `POSTGRES_PASSWORD` | `FAMILYNIDO_POSTGRES_PASSWORD` |
| `OIDC_AUTHORITY` | `FAMILYNIDO_OIDC_AUTHORITY` |
| `OIDC_CLIENT_ID` | `FAMILYNIDO_OIDC_CLIENT_ID` |
| `OIDC_CLIENT_SECRET` | `FAMILYNIDO_OIDC_CLIENT_SECRET` |
| `OIDC_REQUIRE_HTTPS` | `FAMILYNIDO_OIDC_REQUIRE_HTTPS` |
| `GOOGLE_CLIENT_ID` | `FAMILYNIDO_GOOGLE_CLIENT_ID` |
| `GOOGLE_CLIENT_SECRET` | `FAMILYNIDO_GOOGLE_CLIENT_SECRET` |
| `GOOGLE_OAUTH_REDIRECT_URI` | `FAMILYNIDO_GOOGLE_OAUTH_REDIRECT_URI` |
| `EMAIL__ENABLED` | `FAMILYNIDO_EMAIL_ENABLED` |
| `EMAIL__SMTPHOST` | `FAMILYNIDO_EMAIL_SMTPHOST` |
| `EMAIL__SMTPPORT` | `FAMILYNIDO_EMAIL_SMTPPORT` |
| `EMAIL__SMTPUSERNAME` | `FAMILYNIDO_EMAIL_SMTPUSERNAME` |
| `EMAIL__SMTPPASSWORD` | `FAMILYNIDO_EMAIL_SMTPPASSWORD` |
| `EMAIL__SMTPUSESTARTTLS` | `FAMILYNIDO_EMAIL_SMTPUSESTARTTLS` |
| `EMAIL__FROM` | `FAMILYNIDO_EMAIL_FROM` |
| `EMAIL__APPBASEURL` | `FAMILYNIDO_EMAIL_APPBASEURL` |
| `EMAIL__INVITATIONLIFETIME` | `FAMILYNIDO_EMAIL_INVITATIONLIFETIME` |
| `TRAEFIK_NETWORK` | `FAMILYNIDO_TRAEFIK_NETWORK` |
| `TRAEFIK_ROUTER_NAME` | `FAMILYNIDO_TRAEFIK_ROUTER_NAME` |
| `TRAEFIK_HOST` | `FAMILYNIDO_TRAEFIK_HOST` |
| `TRAEFIK_TLS_RESOLVER` | `FAMILYNIDO_TRAEFIK_TLS_RESOLVER` |

**New vars** (no old equivalent; defaults apply if unset):

| Variable | Default | Purpose |
|---|---|---|
| `FAMILYNIDO_DB_HOST` | `db` | PostgreSQL hostname |
| `FAMILYNIDO_DB_PORT` | `5432` | PostgreSQL port |
| `FAMILYNIDO_API_HOST` | `api` | API hostname (for nginx proxy_pass) |
| `FAMILYNIDO_API_PORT` | `8080` | API listen port |
| `FAMILYNIDO_WEB_PORT` | `8080` | Web/nginx listen port |
| `FAMILYNIDO_PROXY_NETWORK` | `traefik` | Reverse proxy Docker network |
| `FAMILYNIDO_VIRTUAL_HOST` | (same as TRAEFIK_HOST) | nginx-proxy VIRTUAL_HOST |
| `FAMILYNIDO_VIRTUAL_PORT` | `8080` | nginx-proxy VIRTUAL_PORT |

**Unchanged vars** (already prefixed):

- `FAMILYNIDO_BASE_URL`
- `FAMILYNIDO_TIMEZONE`
- `GHCR_OWNER`
- `IMAGE_TAG`

After renaming, run `docker compose -f docker-compose.prod.yml config` to
verify all variables resolve correctly before deploying.
