# Host scripts

The deploy scripts, the host layout they manage and the host's own configuration. Commands below run as root on the host from a checkout of the repository root. How a push deploys and rolls back is in the [root README](../README.md#deployment).

## Host layout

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

## Host installation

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

## Host configuration

`host/` holds the host's own configuration at its path on the host: `host/etc/ssh/sshd_config.d/99-hardening.conf` is `/etc/ssh/sshd_config.d/99-hardening.conf`. It covers the infisical-agent config, templates and unit, `env-reload`, Cronicle's compose file, `config.json` and mail templates, sshd, fail2ban, ufw, Docker's `daemon.json`, and `authorized_keys`. No file holds a secret: templates name Infisical keys, and `authorized_keys` holds public keys. The two addresses Cronicle mails from and logs in to SMTP with live in Infisical (`CRONICLE_email_from`, `CRONICLE_mail_options__auth__user`), because this repository is public. Not covered: `rclone.conf` (crypt passwords), Cronicle's `setup.json` (first start only) and its data.

Nothing installs these files. A change is a pull request, and after the merge it is installed by hand, then reloaded:

```
install -m 0644 host/etc/ssh/sshd_config.d/99-hardening.conf /etc/ssh/sshd_config.d/ && sshd -t && systemctl reload ssh
```

The `host drift` Cronicle job compares the host with `host/` on `main` every morning, and the scripts installed by hand (`scripts/installed-copies.txt`: the deploy scripts, their library and the job scripts) with their copies. It lists files that differ, are missing, or sit unlisted in a managed directory (the infisical-agent templates, Cronicle's mail templates), by name only, and fails, so a hand edit on the host or an install that was forgotten shows up as a failed job.
