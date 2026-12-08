# glitchtip

Self-hosted error tracking (GlitchTip 7 on Postgres 18, one process, no Valkey) for the applications on the shared server, served at errors.webgooh.tech. Uptime monitoring stays elsewhere and is disabled here.

## Getting started

The stack is installed and running on the host. The compose file is deployed by this repository's pipeline; `.env` is rendered by `infisical-agent` from the Infisical project `glitchtip` (environment `prod`) through the template `glitchtip.tpl` and `env-reload`. Never write `/opt/glitchtip/.env` by hand.

```
/opt/glitchtip/
  docker-compose.yml   deploy-managed
  .env                 rendered by infisical-agent, root:deploy 0640
  backups/             dumps, owned by uid 999 (the postgres user), mode 0700
```

The Postgres data lives in the named volume `pg-data`, deliberately outside `/opt`: the nightly restic backup copies `/opt`, and a running Postgres data directory copies inconsistently. The consistent copy is the dump in `backups/`, which that backup includes.

### Environment

The keys are listed in `.env.example`.

| Name | Purpose | Example |
| --- | --- | --- |
| `SECRET_KEY` | Django secret, at least 64 hex characters, used nowhere else | `openssl rand -hex 32` |
| `POSTGRES_PASSWORD` | Database password | `openssl rand -hex 24` |
| `DATABASE_URL` | Must use the same password as `POSTGRES_PASSWORD` | `postgres://glitchtip:<password>@postgres:5432/glitchtip` |
| `GLITCHTIP_DOMAIN` | Public URL | `https://errors.webgooh.tech` |
| `DEFAULT_FROM_EMAIL` | Sender address | `errors@webgooh.tech` |
| `EMAIL_URL` | Outgoing mail; outbound SMTP is blocked on the droplet, so `consolemail://` | `consolemail://` |

### Resources

Upstream recommends 512 MB of RAM and at least 256 MB for a single-process install, with about 30 GB of storage per million events a month ([install guide](https://glitchtip.com/documentation/install)). `VALKEY_URL=''` moves the task queue, cache and sessions into Postgres, so no Valkey container is needed; the upstream [sample compose](https://glitchtip.com/assets/compose.sample.yml) suggests the same for a 256-512 MB target, with log ingestion and uptime off. Postgres runs with `max_locks_per_transaction=512` as recommended. Since GlitchTip 7 one process serves HTTP and runs the task worker and scheduler, so `SERVER_ROLE` is gone. `TRUSTED_PROXIES` keeps its default, `private`: cloudflared reaches the container through the Docker gateway, a private address.

The limits are 384 MB for GlitchTip and 256 MB for Postgres, 640 MB in total, with typical use below that. `VTASKS_CONCURRENCY=8` and the Postgres settings (`shared_buffers=64MB`, `max_connections=40`) are starting values chosen for this server, not upstream recommendations: watch memory in Beszel and tune. Free RAM on the server is small (about 160 MB when last measured); if RAM plus swap cannot cover the limits, the droplet needs the next size up.

### Edge and access

All of this is in place:

- **Ingress.** The Cloudflare Tunnel sends `errors.webgooh.tech` straight to `127.0.0.1:3020` (stack `cloudflared`). The DNS record is a proxied CNAME to the tunnel.
- **Cloudflare Access.** `Webgooh Errors` protects the UI (policy `Webgooh Admin`). Bypass apps open only what must be public: `Webgooh Errors ingestion` for the three ingestion path patterns (`/api/*/envelope/`, `/api/*/store/`, `/api/*/security/`), `Webgooh Errors health` for `/_health/` (the uptime check; it only proves the web process is up, not the database), and `Webgooh Errors MCP` for `/mcp`, `/mcp/*` and `/.well-known/oauth-authorization-server*` and `/.well-known/oauth-protected-resource*`. MCP clients authenticate with GlitchTip's own OAuth; the consent page `/oauth/authorize/` stays behind Access, so the person approving a client is signed in to Access too. `minidump` and OTLP `/v1/logs` are not used and stay closed.
- **Rate limiting.** One Cloudflare rule on `POST /api/*` for the host: 10 requests per 10 seconds per IP, blocked for 10 seconds. These are the free-plan limits, and regex operators are not available on that plan, so the rule matches the wildcard path.

Checked from outside without an Access session: the UI answers 302 to the Access login, non-ingestion API paths answer 302, an ingestion POST reaches GlitchTip (403 without a DSN), and the 429 appears after the limit.

## Usage

### First user

Registration is open for the first user only (`ENABLE_USER_REGISTRATION=False` disables self-signup after the first user, [configuration](https://glitchtip.com/documentation/install#configuration); `ENABLE_ORGANIZATION_CREATION=False` is set too). The owner registers in the UI, creates the organization and the projects, and then checks that nobody else can register. From a terminal: `docker compose exec web ./manage.py createsuperuser`.

### DSN

Take each project's DSN from its settings and put it in that application's own secret store. This repository adds no SDK to any application.

### Mail

Outbound SMTP is closed on the droplet, so invitations show up as links in the UI. Use a webhook recipient (Slack, Discord or generic) in the project settings instead of email alerts.

### Monitoring

- Memory and CPU: Beszel shows `glitchtip` and `glitchtip-postgres`; check that both stay inside `mem_limit` during the first week.
- Health: `docker compose ps`, and `curl -fsS http://127.0.0.1:3020/_health/` on the host.
- Logs rotate at 10 MB times 3.

## Deployment

Compose changes ship through this repository (see the [root README](../../README.md#deployment)). The backup script is part of `host/` and installed by hand.

### Backup and restore

`glitchtip-backup.timer` runs `/usr/local/bin/glitchtip-backup` (`host/usr/local/bin/glitchtip-backup`) every day at 06:02 Istanbul: `pg_dump -Fc`, verified with `pg_restore --list`, keeping the last 7 files. The restic backup at 06:45 carries the dumps into the encrypted off-host repository. A failure mails `NOTIFY_EMAIL` (see [Scheduled jobs](../../scripts/README.md#scheduled-jobs)).

Restore:

```
cd /opt/glitchtip
docker compose stop web
docker exec glitchtip-postgres dropdb -U glitchtip glitchtip
docker exec glitchtip-postgres createdb -U glitchtip glitchtip
docker exec glitchtip-postgres pg_restore -U glitchtip -d glitchtip --no-owner /backups/<file>.dump
docker compose up -d --wait
```

An older dump comes from the restic repository: `restic restore <snapshot> --include /opt/glitchtip/backups --target <dir>` with the flags in [Scheduled jobs](../../scripts/README.md#scheduled-jobs).

### Upgrade

Renovate proposes GlitchTip updates. Read the [release blog](https://glitchtip.com/blog/) before a major change. For a minor update on the host:

```
cd /opt/glitchtip
systemctl start glitchtip-backup.service
docker compose pull
docker compose up -d --wait
docker compose logs --tail 50 web
```

Migrations run on start. If something breaks, go back to the previous tag through a pull request and restore the dump if needed. Postgres follows the major of the upstream compose sample, which is 18; `renovate.json` holds back Postgres majors for this stack. Moving to a new major is manual: take a dump, start the new version on an empty volume, then restore the dump.

## Security notes

- `cfonly` in the proxy trusts every Cloudflare address range. Another Cloudflare customer could reach the origin with a forged `Host` and `Cf-Access-Jwt-Assertion` header, because Caddy only checks that the header is present and does not verify its signature.
- The stronger fix is Authenticated Origin Pulls on the zone with mTLS `client_auth` in Caddy. It changes the zone and the host and is not applied yet.
- If Access wildcard paths ever stop matching (an envelope POST answering 302), add each project's exact paths as separate destinations.

## License

[MIT](../../LICENSE)
