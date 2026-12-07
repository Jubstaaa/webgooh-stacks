# Cronicle jobs

The scheduled jobs of the shared Cronicle. Commands below run from the repository root, on the host unless they say otherwise.

The scheduled jobs of the shared Cronicle live in `jobs/`: `events/*.json` are event definitions as the Cronicle API returns them (without `id`, `created`, `modified`, `username` and `api_key`), `scripts/` holds the scripts that `params.script_file` points to, and a category is referenced by its title. Server jobs (`droplet backup`) keep their script here; project jobs (`EnglishCentral lesson booking`) only keep a thin wrapper, the code stays in the project's own repository or directory. The SSH jobs' scripts run on the host through a forced command (below), not as the script Cronicle sends. Secrets never appear in a definition: `${NOTIFY_EMAIL}` is substituted by the sync, and scripts read their tokens from the host or from the environment of the Cronicle container.

`scripts/sync-cronicle.sh plan` prints what would be created or updated and which fields drifted; `apply` does it. Every deploy runs `apply` on the host after the stacks (see [Deployment](../README.md#deployment)); run `plan` locally to preview a change. Events are matched by title. An event that changed its title lists the old one in `replaces`: when only the old event exists, the sync updates it in place (plan prints `rename:`); when both exist it fails and changes nothing. Events that exist only in Cronicle are reported and never deleted, and the API key is passed in a temporary header file, not in arguments or output.

The event `EnglishCentral lesson booking` was `EnglishCentral ders rezervasyonu`; the live event already carries the new title, with its schedule, `algo` random, retries and run history. `replaces` stays so that a recreated old event makes the sync fail instead of booking twice.

| Job | Needs |
| --- | --- |
| `droplet backup` | `/root/.config/rclone/rclone.conf` on the host (crypt passwords in Infisical `droplet-deploy` / `prod` / `/backups`); the key `droplet_backup_key`, which runs `/usr/local/bin/cronicle-droplet-backup`. |
| `restic backup` | The key `restic_backup_key`, which runs `/usr/local/bin/cronicle-restic-backup`: SQLite snapshots and `/opt` into the restic repository `rclone:spaces:webgooh-backups/restic`, 30 daily and 12 monthly snapshots kept, checked for the irreplaceable files after every run. The repository password is `RESTIC_PASSWORD` in Infisical `droplet-deploy` / `prod` / `/backups`, rendered to `/root/.config/restic/password`; the Spaces keys stay in `rclone.conf`. It runs next to `droplet backup` for its first week, then replaces it. Once on the host: `apt-get install restic`, `install -d -m 0700 /root/.config/restic`, and after the agent renders the password, `RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic -r rclone:spaces:webgooh-backups/restic -p /root/.config/restic/password init`. A restore: the same flags with `restore latest --host webgooh --target <dir>`. |
| `restic restore test` | The key `restic_restore_test_key`, which runs `/usr/local/bin/cronicle-restic-restore-test` on the 1st of every month: `restic check` reading a tenth of the data, then a restore of the latest databases, `acw/.env` and the origin certificate keys into a scratch directory, verified. |
| `glitchtip backup` | The key `glitchtip_backup_key`, which runs `/opt/glitchtip/backup.sh`. |
| `EnglishCentral lesson booking` | The key `ec_bot_key`, which runs `/usr/local/bin/cronicle-ec-bot`. `EC_EMAIL` and `EC_PASSWORD` in `/opt/ec-bot/.env` on the host (root, mode 600, no quotes). The image is private and is pulled at release time by `deploy-app ec-bot` with the ec-bot workflow's short-lived token; the job runs the tag in `/opt/ec-bot/release.env` and logs in nowhere. Steps in the [ec-bot README](https://github.com/Jubstaaa/ec-bot#deployment). |
| `host drift` | The key `host_drift_key`, which runs `/usr/local/bin/cronicle-host-drift` (see [Host configuration](../scripts/README.md#host-configuration)). |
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
