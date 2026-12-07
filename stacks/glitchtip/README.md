# glitchtip

Self-hosted error tracking (GlitchTip 6 on Postgres 18, all-in-one, no Valkey) for the applications on the shared server, served at errors.webgooh.tech. Uptime monitoring stays elsewhere and is disabled here.

## Getting started

The stack is installed and running on the host. The compose file is deployed by this repository's pipeline; `.env` is rendered by `infisical-agent` from the Infisical project `glitchtip` (environment `prod`) through the template `glitchtip.tpl` and `env-reload`. Never write `/opt/glitchtip/.env` by hand.

```
/opt/glitchtip/
  docker-compose.yml   deploy-managed
  .env                 rendered by infisical-agent, root 0600
  backup.sh            pg_dump backup, run by Cronicle
  backups/             dumps, owned by uid 999 (the postgres user), mode 0700
```

The Postgres data lives in the named volume `pg-data`, deliberately outside `/opt`: the nightly `droplet backup` tars `/opt`, and a running Postgres data directory copies inconsistently. The consistent copy is the dump in `backups/`, which that tar includes.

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
| `PORTAINER_TEAMS` | Portainer access control label, empty if unused | empty |

### Resources

Upstream recommends 512 MB of RAM and at least 256 MB for an all-in-one install, with about 30 GB of storage per million events a month ([install guide](https://glitchtip.com/documentation/install)). `VALKEY_URL=''` moves the task queue, cache and sessions into Postgres, so no Valkey container is needed; the upstream [sample compose](https://glitchtip.com/assets/compose.sample.yml) suggests the same for a 256-512 MB target, with log ingestion and uptime off. Postgres runs with `max_locks_per_transaction=512` as recommended.

The limits are 384 MB for GlitchTip and 256 MB for Postgres, 640 MB in total, with typical use below that. `VTASKS_CONCURRENCY=8` and the Postgres settings (`shared_buffers=64MB`, `max_connections=40`) are starting values chosen for this server, not upstream recommendations: watch memory in Beszel and tune. Free RAM on the server is small (about 160 MB when last measured); if RAM plus swap cannot cover the limits, the droplet needs the next size up.

### Edge and access

All of this is in place:

- **Proxy.** The vhost `errors.webgooh.tech` is in `webgooh-proxy`. Ingestion paths (`/api/*/envelope/`, `/api/*/store/`, `/api/*/security/`; POST and OPTIONS only, 1 MB body limit) bypass Access; everything else needs the `Cf-Access-Jwt-Assertion` header. An anonymous `GET /` is answered with the backend `/_health/`, which only proves the web process is up, not the database.
- **DNS.** A proxied A record to the droplet.
- **Cloudflare Access.** `Webgooh Errors` protects the UI (policy `Webgooh Admin`); `Webgooh Errors ingestion` is a bypass for the three ingestion path patterns. `minidump` and OTLP `/v1/logs` are not used and stay closed.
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

Compose changes ship through this repository (see the [root README](../../README.md#deployment)). Helper files such as `backup.sh` are not deployed; they are host-side copies.

### Backup and restore

`backup.sh` runs `pg_dump -Fc`, verifies the dump with `pg_restore --list` and keeps the last 7 files. The `/opt` tar of `droplet backup` then carries the dumps into the encrypted off-host copy.

Status: the Cronicle job `glitchtip backup` does not exist yet. Its definition is `jobs/events/glitchtip-backup.json`, disabled until the restricted key below exists. `backup.sh` uses `docker exec`, so the job runs on the host over SSH, like `droplet backup`.

Least-privilege option: do not reuse the root key of `droplet backup`. Create a separate key whose `authorized_keys` entry can run only this script:

```
restrict,command="/opt/glitchtip/backup.sh" ssh-ed25519 <public key> cronicle-glitchtip-backup
```

The one-time steps are in [jobs/README.md](../../jobs/README.md).

Restore:

```
cd /opt/glitchtip
docker compose stop web
docker exec glitchtip-postgres dropdb -U glitchtip glitchtip
docker exec glitchtip-postgres createdb -U glitchtip glitchtip
docker exec glitchtip-postgres pg_restore -U glitchtip -d glitchtip --no-owner /backups/<file>.dump
docker compose up -d --wait
```

An older dump comes from the off-host archive with `rclone copy spaces-crypt:encrypted/droplet/YYYY/MM/<archive>` (the archive the `droplet backup` job writes, see [jobs/README.md](../../jobs/README.md)).

### Upgrade

The image tag stays on `glitchtip/glitchtip:6`. Read the [release blog](https://glitchtip.com/blog/) before a major change. For a minor update on the host:

```
cd /opt/glitchtip
./backup.sh
docker compose pull
docker compose up -d --wait
docker compose logs --tail 50 web
```

Migrations run on start. If something breaks, go back to the previous tag through a pull request and restore the dump if needed. A Postgres major upgrade is manual (dump, empty volume on the new version, restore); `postgres:18` is pinned on purpose.

## Security notes

- `cfonly` in the proxy trusts every Cloudflare address range. Another Cloudflare customer could reach the origin with a forged `Host` and `Cf-Access-Jwt-Assertion` header, because Caddy only checks that the header is present and does not verify its signature.
- The stronger fix is Authenticated Origin Pulls on the zone with mTLS `client_auth` in Caddy. It changes the zone and the host and is not applied yet.
- If Access wildcard paths ever stop matching (an envelope POST answering 302), add each project's exact paths as separate destinations.

## License

[MIT](../../LICENSE)
