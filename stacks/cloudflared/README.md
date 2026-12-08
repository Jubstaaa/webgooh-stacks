# cloudflared

Runs the Cloudflare Tunnel `webgooh-admin`, the ingress for every Cloudflare-proxied hostname on the droplet. The apps and static sites go to kamal-proxy on `127.0.0.1:3100`, `metrics.webgooh.tech` to Beszel on `127.0.0.1:8090` and `errors.webgooh.tech` to GlitchTip on `127.0.0.1:3020`. Those services listen on loopback only, so a request to the droplet's IP cannot reach them: it has to come through the tunnel. For `metrics`, cloudflared also validates the Cloudflare Access token (`access.required` with the app's AUD), because Beszel trusts the Access email header.

The tunnel is remotely managed: its ingress rules and the DNS records (proxied CNAMEs to `<tunnel id>.cfargotunnel.com`) live in Cloudflare, in the Webgooh account. Host networking is needed to reach the loopback ports; the exception is in `scripts/policy-exceptions.txt`.
