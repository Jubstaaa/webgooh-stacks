# webgooh-stacks

The third-party stacks that run on the shared server under `/opt/<name>` (`stacks/`), and the server's own configuration (`host/`). Changes go through a pull request and a validation gate; a merge deploys the stacks. Nobody edits the compose files on the server. Our own apps and sites deploy with Kamal from their repositories.

## Features

- **Policy gate.** Every stack is resolved with `docker compose config` and checked: published ports bound to `127.0.0.1`, no `privileged`, no `network_mode: host` and no `docker.sock` mount unless listed in `scripts/policy-exceptions.txt`, images pinned by an explicit tag (never `latest`), `restart` and `mem_limit` set, no `.env`, `.pem` or `.key` committed. Gitleaks scans the full history. The gate also refuses a `host/root/.ssh/authorized_keys` without the owner key.
- **Plain compose over SSH.** The deploy runs as the `deploy` user, the one Kamal uses, with its own `restrict` key: for each stack it validates the compose file against the host's `.env` (`config -q`), writes it to `/opt/<stack>/docker-compose.yml` and runs `up -d --wait`. An unchanged stack is not recreated.
- **Secrets stay on the host.** `.env` is rendered by `infisical-agent` (`root:deploy 0640`) and never leaves the server.
- **Host configuration as code.** `host/` mirrors the host's configuration and scheduled jobs; `host-drift` compares them with `main` every morning.
- **Least privilege in CI.** The workflow runs only on pushes to `main` and on manual dispatch by the repository owner, in an environment restricted to `main`.

## Architecture

```mermaid
flowchart LR
    PR[Pull request] --> CI[CI gate<br/>compose config, policy, gitleaks, tests]
    CI --> M[Merge to main]
    M --> W[deploy workflow<br/>CI gate on the commit]
    W -->|ssh as deploy| S[/opt/stack/docker-compose.yml<br/>config -q, up -d --wait/]
```

`deploy` is in the docker group, so its key is root-equivalent on the host, as every Kamal key is. The key lives only in the `Production` environment, which is restricted to `main`.

## Usage

### Add a stack

1. Create `stacks/<name>/docker-compose.yml` and `stacks/<name>/.env.example`. The example lists the keys of the host-only `.env` with placeholder values. Published ports bind to `127.0.0.1`, every service has a pinned tag, `restart` and `mem_limit`.
2. Run the gate locally: `scripts/check.sh`.
3. On the host, as root: `install -d -o root -g deploy -m 0750 /opt/<name>`, then `install -o deploy -g deploy -m 0644 /dev/null /opt/<name>/docker-compose.yml`. Add a template and an `infisical-agent` entry calling `env-reload <name>` in `host/`, and let the agent render `/opt/<name>/.env`.
4. Open a pull request. After the merge the deploy installs and starts it.

A service that really needs host networking or the Docker socket gets one line in `scripts/policy-exceptions.txt`, for example `docker-sock beszel/beszel-agent`; the pull request review is the approval.

### Stacks

| Stack | What |
| --- | --- |
| `beszel` | System and container metrics hub with its agent. Notes are in `stacks/beszel/README.md`. |
| `caddy` | TLS and reverse proxy for `acwistanbul.com`, whose DNS is not on Cloudflare. Notes are in `stacks/caddy/README.md`. |
| `cloudflared` | The Cloudflare Tunnel that is the only way into the admin hostnames (metrics, errors). Notes are in `stacks/cloudflared/README.md`. |
| `glitchtip` | Error tracking, Postgres 18 and GlitchTip 7 in one compose file. Setup and operation notes are in `stacks/glitchtip/README.md`. |

### Kamal apps

`acw` (acw-istanbul, private image), `brief` (brief, nginx), `hitslop` (tailwind-hitslop, nginx), `hono-telescope`, `pixelguess` (pixel-guess, nginx), `portfolio` (portfolio, nginx), `standup-mr` (remote connector), `statbox`, `webgooh` and `yasinrofcanin` (yasin-rofcanin, nginx) deploy with Kamal from their own repositories as the `deploy` user (docker group, `restrict` key in `host/home/deploy/.ssh/authorized_keys`). kamal-proxy listens on `127.0.0.1:3100` and the Cloudflare Tunnel (stack `cloudflared`) forwards the app's hostname to it; only `acwistanbul.com`, whose DNS is not on Cloudflare, comes through Caddy (stack `caddy`).

A Kamal app with secrets mounts `/opt/<app>/.env` read-only at `/run/secrets/app.env` and loads it at start. Its `infisical-agent` entry runs `env-reload <app> <uid>` with the uid the container runs as: the file then belongs to that uid with mode 0400, and a changed value restarts the app's running containers (`docker restart`, a few seconds of downtime) instead of recreating a compose stack. Without the uid, `env-reload` treats the name as a compose stack: the file becomes `root:deploy 0640` and the stack is recreated.

A Kamal app with SQLite databases gets snapshots from `app-snapshot` (`scripts/app-snapshot.sh`, installed as `/usr/local/bin/app-snapshot`), which the `deploy` user runs through the one rule in `host/etc/sudoers.d/app-snapshot`. It takes each snapshot as the database owner and checks it with `pragma integrity_check`: `snapshot <running-tag>` before a release, `restore <tag>` (refused while any container labelled `service=<app>` runs) and `prune` after a healthy release; the `kamal` action of deploy-actions calls it. The rule grants nothing `deploy` lacks, since its docker group is root-equivalent; it keeps the snapshot logic in one tested script on the host.

### Scheduled jobs

Backups, the restore test, the image prune and the drift check run as systemd timers on the host: [scripts/README.md](scripts/README.md#scheduled-jobs).

## Development

```
scripts/check.sh                       # resolve every stack, enforce the policy (needs docker compose and jq)
scripts/test/policy.test.sh            # one fixture per policy rule
scripts/test/host-drift.test.sh        # the drift check against a local repository
scripts/test/image-prune.test.sh       # the image prune job against a fake docker
scripts/test/restic-backup.test.sh     # the backup and restore test against a fake restic
scripts/test/notify-failure.test.sh    # the failure mail against a fake curl
sudo bats scripts/test                 # env-reload and app-snapshot (need root, bats and sqlite3)
shellcheck -x scripts/*.sh scripts/test/*.sh host/usr/local/bin/*
```

## Deployment

Merges to `main` that change a file under `stacks/` deploy every stack, after the CI gate passed on the merged commit; other merges deploy nothing. The run fails if a compose file does not validate on the host or a stack does not come up healthy within 180 seconds.

### Roll back

Revert the pull request. The merge of the revert deploys the previous compose file. To redeploy `main` as it is: `gh workflow run deploy.yml --repo Jubstaaa/webgooh-stacks`.

### Emergency (GitHub or the deploy path is down)

As root on the host, for one stack: edit `/opt/<stack>/docker-compose.yml`, then `docker compose --project-directory /opt/<stack> up -d --wait`. Then bring `main` to the same state through a pull request; the next deploy overwrites the file with the one from `main`.

### Host

The host layout, the host configuration in `host/` and the scheduled jobs: [scripts/README.md](scripts/README.md).

### Secrets and settings

| Name | Where | What |
| --- | --- | --- |
| `STACKS_DEPLOY_HOST` | `Production` environment secret | Address of the host. |
| `STACKS_DEPLOY_KNOWN_HOSTS` | `Production` environment secret | Pinned host key for that address (`ssh-keyscan -t ed25519 <host>`, verified out of band). |
| `STACKS_DEPLOY_SSH_KEY` | `Production` environment secret | Private key of `gh-actions-webgooh-stacks-deploy`; the public half is in `host/home/deploy/.ssh/authorized_keys`. To rotate: add the new line, update the secret, deploy, remove the old line. |
| per-stack keys | Infisical, rendered to `/opt/<stack>/.env` | Listed in each stack's `.env.example`. |
| `SMTP_USER`, `SMTP_PASS`, `MAIL_FROM`, `NOTIFY_EMAIL` | Infisical `droplet-deploy` / `prod` / `/jobs`, rendered to `/etc/webgooh-jobs.env` by `jobs.tpl` | Brevo SMTP login, sender and recipient of the failed-job mail. Used only on the host. |

## License

[MIT](LICENSE)
