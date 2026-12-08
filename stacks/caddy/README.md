# caddy

Serves `acwistanbul.com` and `www.acwistanbul.com`, the only hostnames whose DNS is not on Cloudflare, so the Cloudflare Tunnel cannot carry them. Caddy terminates TLS with its own Let's Encrypt certificates, sends `www` to kamal-proxy on `127.0.0.1:3100` and redirects the apex to `www`. It also answers common scanner paths with 404, drops the `Server`, `Via` and `X-Powered-By` headers, and caps request bodies at 20 MB.

The Caddyfile is inline in `docker-compose.yml` as a Compose `configs` entry, so the stack is one file and deploys like the others. A change to it recreates the container. Host networking is needed to reach kamal-proxy on loopback and to bind ports 80 and 443; the exception is in `scripts/policy-exceptions.txt`. Certificates live in the `data` volume. Requests are not logged; errors go to the container log.

When `acwistanbul.com` moves its DNS to Cloudflare, add its hostname to the tunnel and delete this stack.
