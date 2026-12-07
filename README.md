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
| `acw` | `acw-istanbul` | Private image, SQLite snapshots of the Payload database. |
| `standup-mr` | `standup-mr` (remote connector) | SQLite snapshots. |
| `webgooh` | `webgooh` | SQLite snapshots. |
| `ec-bot` | `ec-bot` | A scheduled job (`KIND=job`): no compose file; a release only pulls the private image and records its tag, and the Cronicle job runs it. |

### Kamal apps

`hono-telescope` and `statbox` deploy with Kamal from their own repositories as the `deploy` user (docker group, `restrict` key in `host/home/deploy/.ssh/authorized_keys`). kamal-proxy listens on `127.0.0.1:3100` and Caddy forwards the app's hostname to it.

A Kamal app with secrets mounts `/opt/<app>/.env` read-only at `/run/secrets/app.env` and loads it at start. Its `infisical-agent` entry runs `env-reload <app> <uid>` with the uid the container runs as: the file then belongs to that uid with mode 0400, and a changed value restarts the app's running containers (`docker restart`, a few seconds of downtime) instead of recreating a compose stack. Without the uid, `env-reload` keeps the compose behaviour.

A Kamal app with SQLite databases gets snapshots from `app-snapshot` (`scripts/app-snapshot.sh`, installed as `/usr/local/bin/app-snapshot`), which the `deploy` user runs through the one rule in `host/etc/sudoers.d/app-snapshot`. It reuses deploy-app's snapshot library: `snapshot <running-tag>` before a release, `restore <tag>` (refused while any container labelled `service=<app>` runs) and `prune` after a healthy release; the `kamal` action of deploy-actions calls it. The rule grants nothing `deploy` lacks, since its docker group is root-equivalent; it keeps the snapshot logic in one tested script on the host.

### Static sites

`brief`, `hitslop` (tailwind-hitslop), `pixelguess` (pixel-guess), `portfolio`, `yasinrofcanin` (yasin-rofcanin) and `yasinrofcanin-beta` (yasin-rofcanin-site), served by webgooh-proxy from `/opt/proxy/sites/<site>`.

`stacks/glitchtip/backup.sh` is run by Cronicle on the host from `/opt/glitchtip`. The deploy does not install helper files, only the compose file.

### Cronicle jobs

The scheduled jobs of the shared Cronicle live in `jobs/`: `events/*.json` are event definitions as the Cronicle API returns them (without `id`, `created`, `modified`, `username` and `api_key`), `scripts/` holds the scripts that `params.script_file` points to, and a category is referenced by its title. Server jobs (`droplet backup`) keep their script here; project jobs (`EnglishCentral lesson booking`) only keep a thin wrapper, the code stays in the project's own repository or directory. The SSH jobs' scripts run on the host through a forced command (below), not as the script Cronicle sends. Secrets never appear in a definition: `${NOTIFY_EMAIL}` is substituted by the sync, and scripts read their tokens from the host or from the environment of the Cronicle container.

`scripts/sync-cronicle.sh plan` prints what would be created or updated and which fields drifted; `apply` does it. Every deploy runs `apply` on the host after the stacks (see Deployment); run `plan` locally to preview a change. Events are matched by title. An event that changed its title lists the old one in `replaces`: when only the old event exists, the sync updates it in place (plan prints `rename:`); when both exist it fails and changes nothing. Events that exist only in Cronicle are reported and never deleted, and the API key is passed in a temporary header file, not in arguments or output.

The event `EnglishCentral lesson booking` was `EnglishCentral ders rezervasyonu`; the live event already carries the new title, with its schedule, `algo` random, retries and run history. `replaces` stays so that a recreated old event makes the sync fail instead of booking twice.

| Job | Needs |
| --- | --- |
| `droplet backup` | `/root/.config/rclone/rclone.conf` on the host (crypt passwords in Infisical `droplet-deploy` / `prod` / `/backups`); the key `droplet_backup_key`, which runs `/usr/local/bin/cronicle-droplet-backup`. |
| `restic backup` | The key `restic_backup_key`, which runs `/usr/local/bin/cronicle-restic-backup`: SQLite snapshots and `/opt` into the restic repository `rclone:spaces:webgooh-backups/restic`, 30 daily and 12 monthly snapshots kept, checked for the irreplaceable files after every run. The repository password is `RESTIC_PASSWORD` in Infisical `droplet-deploy` / `prod` / `/backups`, rendered to `/root/.config/restic/password`; the Spaces keys stay in `rclone.conf`. It runs next to `droplet backup` for its first week, then replaces it. Once on the host: `apt-get install restic`, `install -d -m 0700 /root/.config/restic`, and after the agent renders the password, `RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic -r rclone:spaces:webgooh-backups/restic -p /root/.config/restic/password init`. A restore: the same flags with `restore latest --host webgooh --target <dir>`. |
| `restic restore test` | The key `restic_restore_test_key`, which runs `/usr/local/bin/cronicle-restic-restore-test` on the 1st of every month: `restic check` reading a tenth of the data, then a restore of the latest databases, `acw/.env` and the origin certificate keys into a scratch directory, verified. |
| `glitchtip backup` | The key `glitchtip_backup_key`, which runs `/opt/glitchtip/backup.sh`. |
| `EnglishCentral lesson booking` | The key `ec_bot_key`, which runs `/usr/local/bin/cronicle-ec-bot`. `EC_EMAIL` and `EC_PASSWORD` in `/opt/ec-bot/.env` on the host (root, mode 600, no quotes). The image is private and is pulled at release time by `deploy-app ec-bot` with the ec-bot workflow's short-lived token; the job runs the tag in `/opt/ec-bot/release.env` and logs in nowhere. Steps in the [ec-bot README](https://github.com/Jubstaaa/ec-bot#deployment). |
| `host drift` | The key `host_drift_key`, which runs `/usr/local/bin/cronicle-host-drift` (see Host configuration). |
| `image prune` | The key `image_prune_key`, which runs `/usr/local/bin/cronicle-image-prune` on Sundays: dangling layers and third-party images no container uses. The apps' images stay with deploy-app, which keeps each app's live and rollback tag; `docker image prune -a` would remove the rollback image. |
| `brief weekly` | `BRIEF_GH_TOKEN` (fine-grained, Actions read and write on `Jubstaaa/brief` only) in Infisical `droplet-deploy` / `prod` / `/cronicle`, rendered into the Cronicle container environment by `cronicle.tpl`. It dispatches `weekly.yml` on Tuesdays 09:00 Istanbul; a GitHub `schedule` is not used because it starts late or not at all and is disabled after 60 days of inactivity in a public repository. |

The SSH jobs never get a shell on the host. Each one has its own key in `/opt/cronicle/data/.ssh` (root, 0600), bound in `/root/.ssh/authorized_keys` to one script and to the Docker networks:

```
from="172.16.0.0/12",restrict,command="/usr/local/bin/cronicle-droplet-backup" <droplet_backup_key.pub>
from="172.16.0.0/12",restrict,command="/usr/local/bin/cronicle-ec-bot" <ec_bot_key.pub>
from="172.16.0.0/12",restrict,command="/opt/glitchtip/backup.sh" <glitchtip_backup_key.pub>
from="172.16.0.0/12",restrict,command="/usr/local/bin/cronicle-host-drift" <host_drift_key.pub>
from="172.16.0.0/12",restrict,command="/usr/local/bin/cronicle-image-prune" <image_prune_key.pub>
from="172.16.0.0/12",restrict,command="/usr/local/bin/cronicle-restic-backup" <restic_backup_key.pub>
from="172.16.0.0/12",restrict,command="/usr/local/bin/cronicle-restic-restore-test" <restic_restore_test_key.pub>
```

The script Cronicle sends (`jobs/scripts/forced-command.sh`) is ignored; what runs is the host copy. Like the deploy scripts, the host copies are installed by hand from `main`, so changing a job's script is a pull request plus a reinstall:

```
install -m 0755 jobs/scripts/droplet-backup.sh /usr/local/bin/cronicle-droplet-backup
install -m 0755 jobs/scripts/ec-bot.sh /usr/local/bin/cronicle-ec-bot
install -m 0750 stacks/glitchtip/backup.sh /opt/glitchtip/backup.sh
install -m 0755 jobs/scripts/host-drift.sh /usr/local/bin/cronicle-host-drift
install -m 0755 jobs/scripts/image-prune.sh /usr/local/bin/cronicle-image-prune
install -m 0755 jobs/scripts/restic-backup.sh /usr/local/bin/cronicle-restic-backup
install -m 0755 jobs/scripts/restic-restore-test.sh /usr/local/bin/cronicle-restic-restore-test
```

A new SSH job: generate its key with `ssh-keygen -t ed25519 -N '' -C cronicle-<job> -f /opt/cronicle/data/.ssh/<job>_key`, add its line as above, and test from a container: `ssh -i <key> root@host.docker.internal` must run the script whatever command is asked for.

One-time steps for the owner: copy the Cronicle API key `stacks-sync` (privileges `create_events` and `edit_events` only; create it in the admin UI if it is missing) into Infisical `droplet-deploy` / `prod` / `/cronicle-sync` as `CRONICLE_API_KEY`, next to `NOTIFY_EMAIL` (the address the events already notify). `infisical-agent` renders both into `/etc/webgooh-stacks/cronicle-sync.env` on the host. The sync runs on the host against `http://127.0.0.1:3012`, so no Cloudflare Access token or bypass is needed and the key never leaves the host.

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

### Host layout

```
/usr/local/bin/deploy-stacks   copy of scripts/deploy-stacks.sh, root 0755, installed by hand
/usr/local/bin/deploy-app      copy of scripts/deploy-app.sh, the same
/usr/local/bin/deploy-site     copy of scripts/deploy-site.sh, the same
/usr/local/lib/webgooh-stacks/ copy of scripts/lib/, root 0755, the same
/opt/stacks/
  allowed                      stack and app names the deploy may touch, one per line
  deploy.log                   one line per deploy, skip, rollback and refusal
  previous/<stack>.yml         compose file before the last change, for rollback
  sites/<site>/                each static site's release record and history, root 0700, outside what its key can upload to
/etc/webgooh-stacks/           root 0700
  cronicle-sync.env            CRONICLE_API_KEY and NOTIFY_EMAIL, rendered by infisical-agent, root 0600
/opt/<stack> or /opt/<app>/
  docker-compose.yml           deploy-managed, never edit by hand
  deploy.env                   apps only, deploy-managed
  release.env                  apps only, written by deploy-app: the running tag and the rollback target
  .env                         rendered by infisical-agent, root 0600, never in git
  ...                          data and helper files, never touched by the deploy
```

Compose runs with `--project-directory /opt/<stack> -p <stack>`, so project and volume names are the ones a hand-run `docker compose` in that directory produces. Adopting a running stack therefore keeps its volumes.

#### Host installation

As root on the host, once. The host needs `git`, `flock`, `docker compose`, `jq`, `curl` and bash 4 or later.

```
install -m 0755 scripts/deploy-stacks.sh /usr/local/bin/deploy-stacks
install -m 0755 scripts/deploy-app.sh /usr/local/bin/deploy-app
install -m 0755 scripts/deploy-site.sh /usr/local/bin/deploy-site
install -d -m 0755 /usr/local/lib/webgooh-stacks
install -m 0644 scripts/lib/*.sh /usr/local/lib/webgooh-stacks/
install -d -m 0755 /opt/stacks
printf 'glitchtip\n' > /opt/stacks/allowed
install -d -m 0700 /etc/webgooh-stacks
```

For the Cronicle plan step, add an `infisical-agent` template that renders `/etc/webgooh-stacks/cronicle-sync.env` from `droplet-deploy` / `prod` / `/cronicle-sync` with an `execute` hook `chmod 600` on that file; the template and the `config.yaml` entry are in pull request #10.

Generate a dedicated key pair on a trusted machine (`ssh-keygen -t ed25519 -f stacks-deploy -C webgooh-stacks-deploy -N ''`), keep the private half only as the secret `STACKS_DEPLOY_SSH_KEY`, and add this line to `/root/.ssh/authorized_keys` with the public half:

```
restrict,command="/usr/local/bin/deploy-stacks" ssh-ed25519 <public key> webgooh-stacks-deploy
```

Set the repository variable `STACKS_DEPLOY` to `true` last, once the script, the allow-list, the key line and the three secrets are in place: the deploy job is skipped until then.

`restrict` disables pty, forwarding and agent use. To rotate: add the new line, update the secret, deploy, remove the old line.

The host scripts are copies installed by hand, deliberately not by the deploy: a release that could replace its own forced command would turn the deploy key into root on the host. After a pull request changes `scripts/deploy-*.sh` or `scripts/lib/`, reinstall them from `main` and check with `cmp`. `deploy-site` needs `rrsync`, which ships with rsync 3.2.4 and later.

#### Host configuration

`host/` holds the host's own configuration at its path on the host: `host/etc/ssh/sshd_config.d/99-hardening.conf` is `/etc/ssh/sshd_config.d/99-hardening.conf`. It covers the infisical-agent config, templates and unit, `env-reload`, Cronicle's compose file, `config.json` and mail templates, sshd, fail2ban, ufw, Docker's `daemon.json`, and `authorized_keys`. No file holds a secret: templates name Infisical keys, and `authorized_keys` holds public keys. The two addresses Cronicle mails from and logs in to SMTP with live in Infisical (`CRONICLE_email_from`, `CRONICLE_mail_options__auth__user`), because this repository is public. Not covered: `rclone.conf` (crypt passwords), Cronicle's `setup.json` (first start only) and its data.

Nothing installs these files. A change is a pull request, and after the merge it is installed by hand, then reloaded:

```
install -m 0644 host/etc/ssh/sshd_config.d/99-hardening.conf /etc/ssh/sshd_config.d/ && sshd -t && systemctl reload ssh
```

The `host drift` Cronicle job compares the host with `host/` on `main` every morning, and the scripts installed by hand (`scripts/installed-copies.txt`: the deploy scripts, their library and the job scripts) with their copies. It lists files that differ, are missing, or sit unlisted in a managed directory (the infisical-agent templates, Cronicle's mail templates), by name only, and fails, so a hand edit on the host or an install that was forgotten shows up as a failed job.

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
