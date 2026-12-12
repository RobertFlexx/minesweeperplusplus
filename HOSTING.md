# Docker + Cloudflare Tunnel

`compose.yaml` runs the Minesweeper++ online server on a public HTTPS hostname such as `minesweeper.example.com`. The host needs no open or forwarded ports.

```
game client ──https://minesweeper.example.com──▶ Cloudflare ──▶ minesweeper-tunnel ──http://127.0.0.1:8848──▶ minesweeper-server
```

| Container | Role |
| --- | --- |
| `minesweeper-server` | `ms-server`, listening on 127.0.0.1:8848 inside its container |
| `minesweeper-tunnel` | `cloudflared`, sharing the server's network namespace |

The server only accepts plain HTTP from loopback, and Cloudflare provides the HTTPS. So `cloudflared` runs with `network_mode: service:server` and reaches the server at `127.0.0.1:8848`.

## 1. Create the tunnel

In the [Cloudflare dashboard](https://one.dash.cloudflare.com/) (Zero Trust), under **Networks > Tunnels**:

1. **Create a tunnel**, choose **Cloudflared**, and name it `minesweeper`.
2. On the install screen, copy the token: the long string after `--token`. Skip the install commands, because compose runs the connector.

## 2. Add the public hostname

Your domain must use Cloudflare DNS.

1. Open the tunnel and go to **Public hostnames** (or **Published application routes**) **> Add**.
2. **Subdomain** `minesweeper`, **Domain** your domain.
3. **Service type** `HTTP`, **URL** `127.0.0.1:8848`. Use `127.0.0.1`, not `localhost`.
4. Save. Cloudflare creates the DNS record and serves HTTPS.

## 3. Start it

In the project root:

```sh
cp .env.example .env      # paste the token into TUNNEL_TOKEN
docker compose up -d --build
docker compose logs -f tunnel
```

`Registered tunnel connection` lines mean the tunnel is up, and the dashboard shows the tunnel as **Healthy**. Check `https://minesweeper.example.com/readyz`, which should return `ok`.

Players press F6 in `minesweeper-online` and enter `https://minesweeper.example.com` in **Server**.

## Operating the server

| Task | Command |
| --- | --- |
| Logs | `docker compose logs -f server tunnel` |
| Rebuild after code changes | `docker compose up -d --build` |
| Stop | `docker compose down` (the `minesweeper_data` volume survives) |
| Close signups | set `MS_REGISTRATION=false` in `.env`, then `docker compose up -d` |

Account data lives in the `minesweeper_data` volume (`/data/accounts.json` and its journal). Admin and backup commands need the server stopped, because they take the database lock:

```sh
docker compose stop server tunnel
docker compose run --rm --no-deps server -data /data/accounts.json -admin reset-password -account player
docker compose run --rm --no-deps -v "$PWD/backups:/backups" server -data /data/accounts.json -backup /backups/backup.json
docker compose up -d
```

The container runs as uid 10001, so create `backups/` with `mkdir -p backups && chown 10001 backups` first.

**Connections:** each player in a room keeps one request open while it waits for updates, so cloudflared holds about one connection to the server per player. The server allows 2048 by default (`-max-conns` to change it).

**Client IPs:** requests reach the server from 127.0.0.1, so for plain HTTP from loopback the server takes the player's address from Cloudflare's `CF-Connecting-IP` header. Per-IP login limits (12 per minute) therefore apply to each player separately. The header is ignored on TLS and non-loopback connections, where it could be forged.
