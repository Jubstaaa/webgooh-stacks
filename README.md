# webgooh-stacks

Compose definitions of everything that runs on one shared server under `/opt/<name>`, managed as code: third-party stacks (`stacks/`) and the compose files and deploy settings of our own apps (`apps/`). It also holds the forced commands the apps' and static sites' deploy keys are bound to, so a CI key can release an image or upload a site and do nothing else on the host. Changes go through a pull request, a validation gate and an automatic deploy with rollback. Nobody edits the compose files on the server.

## Features

- **Policy gate.** Every stack is resolved with `docker compose config` and checked: published ports bound to `127.0.0.1`, no `privileged`, no `network_mode: host` and no `docker.sock` mount unless listed in `scripts/policy-exceptions.txt`, images pinned by an explicit tag (never `latest`), `restart` and `mem_limit` set, no `.env`, `.pem` or `.key` committed. Gitleaks scans the full history.
- **The key carries no payload.** The deploy key can run one script. The only input it accepts is a 40-hex commit sha. The host fetches that commit from the fixed repository URL itself and requires it to be on `main`, so a stolen key cannot ship arbitrary compose files.
- **App and site keys carry no commands.** Each app's deploy key is bound to `deploy-app <app>` and accepts only `release <tag> [<digest>|-] [restore]`; the compose file and every other setting come from `apps/<app>/` on the host, which passed the same policy as the stacks. Each static site's key is bound to `deploy-site <site>`: an upload confined by `rrsync -munge` to that site's release directory (uploaded symlinks are stored inert), then `activate` or `rollback`; the release record is kept outside that directory. A leaked app or site key can ship an image CI built or change a site's files, never run a shell on the host.
- **Narrow scope.** Only stacks named in the host allow-list are touched, and only their `docker-compose.yml`. `.env` (rendered by `infisical-agent`), data volumes, other files and other stacks are never modified.
- **Adoption without churn.** A stack whose compose file is byte-identical to the installed one is skipped, so adopting a hand-installed stack is a no-op.
- **Automatic rollback.** A new file is validated on the host, installed, brought up with `up -d --wait` and checked for stopped services. Any failure restores that stack's previous compose file and fails the run.
- **Cronicle jobs from the same commit.** After the stacks, the host runs `scripts/sync-cronicle.sh apply` from the deployed commit against the local Cronicle, so `jobs/` is the source of truth for Cronicle events. Nothing from the runner chooses its mode or arguments, and Cronicle's API is never exposed through Cloudflare Access.
- **Serialised and logged.** A host lock prevents parallel deploys; every deploy, skip, rollback and refusal is one line in `/opt/stacks/deploy.log`.
- **Least privilege in CI.** The workflow runs only on pushes to `main` and on manual dispatch by the repository owner, in an environment restricted to `main`.

## Architecture

```mermaid
flowchart LR
    PR[Pull request] --> CI[CI gate<br/>compose config, policy, gitleaks]
    CI --> M[Merge to main]
    M --> W[deploy workflow<br/>gate again, sha only]
    W -->|forced command| H[deploy-stacks on the host]
    H -->|git fetch of that sha from GitHub| R[Release]
    R --> S[/opt/stack/docker-compose.yml<br/>up -d --wait/]
    S -->|failure| B[Previous compose restored]
```

`stacks/` holds third-party stacks and `apps/` the compose files and deploy settings of our own apps; each installs to `/opt/<name>` on the host. Three forced commands on the host are the only way in: `deploy-stacks` (this repository's key, a commit sha only), `deploy-app <app>` and `deploy-site <site>` (each app's and site's key, a release only). `jobs/` defines the Cronicle events, synced from the same commit, and `host/` mirrors the host's own configuration, checked daily for drift.

## Usage

### Add a stack

1. Create `stacks/<name>/docker-compose.yml` and `stacks/<name>/.env.example`. The example lists the keys of the host-only `.env` with placeholder values. Published ports bind to `127.0.0.1`, every service has a pinned tag, `restart` and `mem_limit`.
2. Run the gate locally: `scripts/check.sh`.
3. On the host, as root: create `/opt/<name>`, let `infisical-agent` render `/opt/<name>/.env`, and add `<name>` on its own line to `/opt/stacks/allowed`. A stack that is not in that file is never deployed.
4. Open a pull request. After the merge the deploy installs and starts it.

A service that really needs host networking or the Docker socket gets one line in `scripts/policy-exceptions.txt`, for example `docker-sock beszel/beszel-agent`; the pull request review is the approval.

### Add an app

An app is our own image, released by its repository's deploy workflow through `deploy-app`.

1. Create `apps/<name>/docker-compose.yml` (image `ghcr.io/jubstaaa/<image>:${IMAGE_TAG:-latest}`, the same rules as a stack), `apps/<name>/.env.example` and `apps/<name>/deploy.env` with `IMAGE`, `SERVICE`, `CONTAINER`, `HEALTH_URL` (a host URL that touches the database), `SQLITE_DBS` (absolute paths inside `/opt/<name>`, space-separated, or empty), `KEEP_SNAPSHOTS`, `KEEP_IMAGES` and `PRIVATE_IMAGE` (`true` when the image needs a registry login).
2. On the host, as root: create `/opt/<name>`, let `infisical-agent` render its `.env`, and add `<name>` to `/opt/stacks/allowed`. The next deploy of this repository installs the two files; the app's first release starts it.
3. Generate the app's key and add `restrict,command="/usr/local/bin/deploy-app <name>" ssh-ed25519 <public key> gh-actions-<repo>-deploy` to `/root/.ssh/authorized_keys`. The private half goes to the app repository's deploy secret.

A scheduled job instead of a service gets only `apps/<name>/deploy.env` with `KIND=job`, `IMAGE`, `KEEP_IMAGES` and `PRIVATE_IMAGE`: a release pulls the image with the deploy's token and writes its tag to `/opt/<name>/release.env`, which the job's script in `jobs/scripts/` reads.

The app repository's workflow releases with the deploy-actions `compose` action, which sends only the tag, the digest and, for a private image, a short-lived registry token. A change to the compose file or to `deploy.env` is a pull request here; deploy-stacks brings the app up again on its released tag.

### Add a static site

1. On the host: `install -d /opt/proxy/sites/_releases/<site>` and a Caddy site block in webgooh-proxy.
2. Add `restrict,command="/usr/local/bin/deploy-site <site>" ssh-ed25519 <public key> gh-actions-<repo>-deploy` to `authorized_keys`.

The site repository's workflow uses the deploy-actions `static` action.

### Stacks

| Stack | What |
| --- | --- |
| `beszel` | System and container metrics hub with its agent. Notes are in `stacks/beszel/README.md`. |
| `cloudflared` | The Cloudflare Tunnel that is the only way into the admin hostnames (cron, metrics, errors). Notes are in `stacks/cloudflared/README.md`. |
| `glitchtip` | Error tracking, Postgres 18 and GlitchTip 6 in one compose file. Setup and operation notes are in `stacks/glitchtip/README.md`. |

### Apps

| App | Repository | Notes |
| --- | --- | --- |
| `ec-bot` | `ec-bot` | A scheduled job (`KIND=job`): no compose file; a release only pulls the private image and records its tag, and the Cronicle job runs it. |

### Kamal apps

`acw` (acw-istanbul, private image), `hono-telescope`, `standup-mr` (remote connector), `statbox` and `webgooh` deploy with Kamal from their own repositories as the `deploy` user (docker group, `restrict` key in `host/home/deploy/.ssh/authorized_keys`). kamal-proxy listens on `127.0.0.1:3100` and Caddy forwards the app's hostname to it.

A Kamal app with secrets mounts `/opt/<app>/.env` read-only at `/run/secrets/app.env` and loads it at start. Its `infisical-agent` entry runs `env-reload <app> <uid>` with the uid the container runs as: the file then belongs to that uid with mode 0400, and a changed value restarts the app's running containers (`docker restart`, a few seconds of downtime) instead of recreating a compose stack. Without the uid, `env-reload` keeps the compose behaviour.

A Kamal app with SQLite databases gets snapshots from `app-snapshot` (`scripts/app-snapshot.sh`, installed as `/usr/local/bin/app-snapshot`), which the `deploy` user runs through the one rule in `host/etc/sudoers.d/app-snapshot`. It reuses deploy-app's snapshot library: `snapshot <running-tag>` before a release, `restore <tag>` (refused while any container labelled `service=<app>` runs) and `prune` after a healthy release; the `kamal` action of deploy-actions calls it. The rule grants nothing `deploy` lacks, since its docker group is root-equivalent; it keeps the snapshot logic in one tested script on the host.

### Static sites

`brief`, `hitslop` (tailwind-hitslop), `pixelguess` (pixel-guess), `portfolio`, `yasinrofcanin` (yasin-rofcanin) and `yasinrofcanin-beta` (yasin-rofcanin-site), served by webgooh-proxy from `/opt/proxy/sites/<site>`.

`stacks/glitchtip/backup.sh` is run by Cronicle on the host from `/opt/glitchtip`. The deploy does not install helper files, only the compose file.

### Cronicle jobs

Scheduled jobs, their SSH keys and how a job's script is installed: [jobs/README.md](jobs/README.md).

## Development

```
scripts/check.sh                       # resolve every stack, enforce the policy (needs docker compose and jq)
scripts/test/policy.test.sh            # one fixture per policy rule
scripts/test/deploy-stacks.test.sh     # host script against a fake docker, a local git repository and a stub sync (needs flock)
scripts/test/sync-cronicle.test.sh      # Cronicle sync against a fake API
bats scripts/test                      # deploy-app, deploy-site and the release scripts against a fake docker (needs bats, sqlite3; release-app-snapshots.bats as root)
shellcheck -x scripts/*.sh scripts/lib/release-app.sh scripts/lib/prune-images.sh scripts/lib/release-site.sh scripts/test/*.sh stacks/*/*.sh jobs/scripts/*.sh
```

## Deployment

Merges to `main` deploy through the forced command. The run fails if a stack did not come up healthy and was rolled back.

After the stacks, the forced command runs `scripts/sync-cronicle.sh apply` from the deployed commit against `http://127.0.0.1:3012`, with the key from `/etc/webgooh-stacks/cronicle-sync.env`. The sync lines appear in the workflow output and in `/opt/stacks/deploy.log`, prefixed with `cronicle`. Without that file or with an empty key the step logs `cronicle sync skipped: no key` and the run stays green; a commit without `jobs/` (a rollback to before the jobs existed) is skipped the same way. A failed sync, for example Cronicle unreachable, logs `cronicle sync failed, the stacks are deployed` and fails the run: the stacks are already up, only the Cronicle update is missing. Edits made in the Cronicle UI to a managed event are overwritten by the next deploy.

### Roll back

Automatic: a failed `up` or an unhealthy stack restores the previous compose file on the host and the run fails.

Manual, to any commit already on `main`:

```
gh workflow run deploy.yml --repo Jubstaaa/webgooh-stacks --ref main -f ref=<commit-sha>
gh run watch --repo Jubstaaa/webgooh-stacks
```

The host refuses commits that are not on `main`. Better is a revert pull request, which keeps `main` equal to what runs.

### Emergency (GitHub or the deploy path is down)

As root on the host, for one stack:

```
cp /opt/stacks/previous/<stack>.yml /opt/<stack>/docker-compose.yml
docker compose --project-directory /opt/<stack> -p <stack> up -d --wait
echo "$(date -u +%FT%TZ) MANUAL <stack> restored previous compose" >> /opt/stacks/deploy.log
```

Then fix `main` through a pull request. The next deploy overwrites the file with the one from `main`.

### Host

The host layout, the one-time installation of the deploy scripts and the host configuration in `host/`: [scripts/README.md](scripts/README.md).

### Secrets and settings

| Name | Where | What |
| --- | --- | --- |
| `STACKS_DEPLOY_HOST` | repository secret | Address of the host, used only by `deploy.yml`. |
| `STACKS_DEPLOY_KNOWN_HOSTS` | repository secret | Pinned host key for that address (`ssh-keyscan -t ed25519 <host>`, verified out of band). |
| `STACKS_DEPLOY_SSH_KEY` | repository secret | Private key for the forced command. Only the public half exists on the host. |
| per-stack keys | Infisical, rendered to `/opt/<stack>/.env` | Listed in each stack's `.env.example`. |
| `CRONICLE_API_KEY`, `NOTIFY_EMAIL` | Infisical `droplet-deploy` / `prod` / `/cronicle-sync`, rendered to `/etc/webgooh-stacks/cronicle-sync.env` | Cronicle key `stacks-sync` (`create_events`, `edit_events`) and the failure notification address. Used only on the host. |
| `STACKS_DEPLOY` | repository variable | Set to `true` to enable the deploy job. While unset, pushes to `main` skip the deploy and stay green. |

The three secrets belong to the `Production` environment, which is restricted to `main`.

## License

[MIT](LICENSE)
