# Host scripts

The host layout, the host's own configuration in `host/` and the scheduled jobs. Commands below run as root on the host from a checkout of the repository root. How a push deploys is in the [root README](../README.md#deployment).

## Host layout

```
/opt/<stack>/                  root:deploy 0750
  docker-compose.yml           deploy:deploy 0644, written by the deploy, never edit by hand
  .env                         root:deploy 0640, rendered by infisical-agent, never in git
  ...                          data and helper files, never touched by the deploy
/usr/local/bin/app-snapshot    copy of scripts/app-snapshot.sh, root 0755, installed by hand
```

The deploy runs `docker compose --project-directory /opt/<stack>`, so project and volume names are the ones a hand-run `docker compose` in that directory produces.

`app-snapshot` is installed by hand, deliberately not by a deploy, because `deploy` runs it as root through `host/etc/sudoers.d/app-snapshot`. After a pull request changes it, reinstall it from `main` (`install -m 0755 scripts/app-snapshot.sh /usr/local/bin/app-snapshot`) and check with `cmp`. The host needs `sqlite3` and `setpriv` for it.

## Host configuration

`host/` holds the host's own configuration at its path on the host: `host/etc/ssh/sshd_config.d/00-hardening.conf` is `/etc/ssh/sshd_config.d/00-hardening.conf`. It covers the infisical-agent config, templates and unit, `env-reload`, the scheduled jobs (their systemd units and scripts), sshd, fail2ban, ufw, Docker's `daemon.json`, and `authorized_keys`. No file holds a secret: templates name Infisical keys, and `authorized_keys` holds public keys. The address the failed-job mail comes from and the SMTP login live in Infisical, because this repository is public. Not covered: `rclone.conf` (crypt passwords).

Nothing installs these files. A change is a pull request, and after the merge it is installed by hand, then reloaded:

```
install -m 0644 host/etc/ssh/sshd_config.d/00-hardening.conf /etc/ssh/sshd_config.d/ && rm -f /etc/ssh/sshd_config.d/99-hardening.conf && sshd -t && systemctl reload ssh
```

`host-drift.timer` compares the host with `host/` on `main` every morning, and the script installed by hand (`scripts/installed-copies.txt`: `app-snapshot`) with its copy. It lists files that differ, are missing, or sit unlisted in a managed directory (the infisical-agent templates), by name only, and fails, so a hand edit on the host or an install that was forgotten shows up as a failed job and a mail.

## Scheduled jobs

systemd timers on the host run the host's jobs. Each unit and script is in `host/` at its path on the host; the timers carry the `Europe/Istanbul` zone (the host clock is UTC) and `Persistent=true`, so a run missed while the host was down starts at boot.

| Timer | When (Istanbul) | What |
| --- | --- | --- |
| `glitchtip-backup` | daily 06:02 | `pg_dump` of GlitchTip into `/opt/glitchtip/backups`, see [the GlitchTip README](../stacks/glitchtip/README.md#backup-and-restore) |
| `restic-backup` | daily 06:45 | SQLite snapshots of the databases listed in `host/etc/restic/databases` and `/opt` into the restic repository `rclone:spaces:webgooh-backups/restic`, 30 daily and 12 monthly snapshots kept, checked for the irreplaceable files after every run. Log: `/var/log/restic-backup.log` |
| `restic-restore-test` | 1st of the month 07:15 | `restic check` reading a tenth of the data, then the latest databases and `acw/.env` restored into a scratch directory and verified |
| `image-prune` | Sundays 05:40 | dangling layers and third-party images no container uses. The apps' images stay with Kamal, which keeps the rollback image; `docker image prune -a` would remove it |
| `host-drift` | daily 07:30 | the check above |

Every job service has `OnFailure=notify-failure@%n.service`, which mails the unit's status and last 60 log lines to `NOTIFY_EMAIL` through Brevo SMTP with curl. The SMTP login, the sender and the recipient come from `/etc/webgooh-jobs.env`, rendered by infisical-agent (`jobs.tpl`). A timer that never fires sends nothing: `systemctl list-timers` shows the last and next runs.

Install or update, as root from a checkout of `main`:

```
install -D -m 0644 host/etc/restic/databases /etc/restic/databases
install -m 0755 host/usr/local/bin/{glitchtip-backup,restic-backup,restic-restore-test,image-prune,host-drift,notify-failure} /usr/local/bin/
install -m 0644 host/etc/systemd/system/*.{service,timer} /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now glitchtip-backup.timer restic-backup.timer restic-restore-test.timer image-prune.timer host-drift.timer
```

Run one by hand with `systemctl start <job>.service` (it waits until the job ends) and read it with `journalctl -u <job>.service`.

The restic password is `RESTIC_PASSWORD` in Infisical `droplet-deploy` / `prod` / `/backups`, rendered to `/root/.config/restic/password`; the Spaces keys stay in `/root/.config/rclone/rclone.conf`. A restore:

```
RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic -r rclone:spaces:webgooh-backups/restic -p /root/.config/restic/password restore latest --host webgooh --target <dir>
```
