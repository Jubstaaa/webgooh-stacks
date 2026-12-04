# cloudflared

Runs the Cloudflare Tunnel `webgooh-admin`, the only way into the admin hostnames `cron`, `metrics` and `errors.webgooh.tech`. Their Caddy sites listen on `127.0.0.1:8080` only, so a request to the droplet's IP cannot reach them: it has to come through the tunnel, behind Cloudflare Access, which is what makes the Access headers trustworthy at the origin.

The tunnel is remotely managed: its ingress rules (each hostname to `http://127.0.0.1:8080`) and the DNS records (proxied CNAMEs to `<tunnel id>.cfargotunnel.com`) live in Cloudflare, in the Webgooh account. Host networking is needed to reach Caddy on loopback; the exception is in `scripts/policy-exceptions.txt`.
