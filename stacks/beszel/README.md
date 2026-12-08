# beszel

Self-hosted system and container metrics hub (Beszel) with its agent for the shared server, served at metrics.webgooh.tech.

## Getting started

The stack is installed and running on the host. The compose file is deployed by this repository's pipeline; `.env` is rendered by `infisical-agent` from the Infisical project `beszel`. Never write `/opt/beszel/.env` by hand.

```
/opt/beszel/
  docker-compose.yml   deploy-managed
  .env                 rendered by infisical-agent, root 0600
  data/                hub data (data.db), snapshotted by the droplet backup job
  agent_data/          agent state
  socket/              unix socket shared by hub and agent
```

| Service | Image | Notes |
| --- | --- | --- |
| `beszel` | `henrygd/beszel` | Hub, published on `127.0.0.1:8090` only, 192 MB. |
| `beszel-agent` | `henrygd/beszel-agent` | Host networking to read real interface counters, 64 MB. Listens on no network interface: it talks to the hub over `/opt/beszel/socket/beszel.sock`. |

The agent mounts `/var/run/docker.sock` read-only to collect per-container stats, logs and inspect info. It cannot exec, stop or change containers through the API it uses, but a Docker socket is powerful, so `docker-sock` and `network-host` for `beszel/beszel-agent` are the two reviewed entries in `scripts/policy-exceptions.txt`. After a Docker daemon upgrade recreate the agent (`docker compose up -d --force-recreate beszel-agent`), because the socket bind mount keeps the old inode.

### Environment

The keys are listed in `.env.example`.

| Name | Purpose | Example |
| --- | --- | --- |
| `BESZEL_TOKEN` | Universal registration token the agent presents to the hub | generated in the hub |
| `HEARTBEAT_URL` | URL the hub pings to report that it is alive | `https://example.invalid/ping` |

### Notes moved from the compose comments

- The agent only collects metrics, logs and inspect info; the hub option `CONTAINER_DETAILS=false` turns the details off.
- `SHARE_ALL_SYSTEMS` makes every user see all systems; the data is one machine's CPU and memory.
- Password login stays enabled as the way back in if Access is misconfigured; the login form is unreachable from the internet. The email in the Access header must already exist as a Beszel user.
- `KEY` is the hub public key and safe to commit; `TOKEN` comes from `.env`.
- Image bumps change tag and digest together.

### Access

The hub is reached through the Cloudflare Tunnel, behind Cloudflare Access; cloudflared validates the Access token before forwarding (stack `cloudflared`). `TRUSTED_AUTH_HEADER` takes the user from the `Cf-Access-Authenticated-User-Email` header, which is safe only while Access guards the hostname and the hub listens on loopback only. Only emails that exist as Beszel users get in. Removing the Access application requires dropping the variable in the same change. Sign out at `https://metrics.webgooh.tech/cdn-cgi/access/logout`: Beszel's own logout button ends only its browser session, and the header signs the next request straight back in.

## Deployment

Merges to `main` deploy the compose file when `beszel` is in `/opt/stacks/allowed`. To enable it, as root on the host: `echo beszel >> /opt/stacks/allowed`, then trigger the deploy (`gh workflow run deploy.yml --repo Jubstaaa/webgooh-stacks --ref main -f ref=<main sha>`). The repository file differs from the installed one only by the removed YAML comments (the resolved `docker compose config` is identical, so no container is recreated); the deploy installs it and logs `deployed beszel`. After that, further deploys log `unchanged beszel`.

### Upgrade

1. Pick the new tag and read the release notes.
2. Resolve digests: `docker buildx imagetools inspect henrygd/beszel:<tag>` and the same for `henrygd/beszel-agent:<tag>`.
3. Change both images to `<tag>@sha256:<digest>` in one pull request. Hub and agent stay on the same version.
4. Merge; the deploy brings the stack up and rolls back on failure.

### Backup

The nightly `droplet backup` job snapshots `/opt`, including `data/data.db`. Restore by putting the file back into `/opt/beszel/data` while the hub is stopped.
