# Route proxy

Re-serves RideWithGPS routes in a shape an Edge 540 can actually swallow.

## Why this exists

Two hard constraints make a direct device-to-RideWithGPS call impossible:

1. **Connect IQ caps web responses at roughly 8–32 kB**, varying by device *and*
   paired phone OS, and inflates the body into Monkey C objects needing about
   twice that in memory. A 2000-point route is ~60 kB of JSON. Over the limit
   returns `-402 NETWORK_RESPONSE_TOO_LARGE`.
2. **The Garmin SDK exposes no turn maneuver types** — only `nameOfNextPoint` as
   a string. Our turn banner can only come from the RideWithGPS cue sheet.

So the Worker simplifies the polyline, maps turn types, encodes to binary, and
serves fixed-size chunks. See [`../docs/wire-format.md`](../docs/wire-format.md).

Mapping turns here rather than on the device means adapting to a RideWithGPS
change is a deploy, not a firmware sideload.

## Setup

Requires a RideWithGPS API client. Create one in your RideWithGPS account
settings and grant the **routes** scope only — trips are recorded rides, which
this app never reads.

### Getting an auth token

The API key identifies the *application*; the auth token identifies *you*. Both
are needed.

The "Create new Auth Token" button on the client edit page is **organization
accounts only**. On a personal account you exchange email and password once:

```bash
read -r -p "RWGPS email: " RW_EMAIL
read -rs -p "RWGPS password: " RW_PASS; echo
read -r -p "RWGPS API key: " RW_KEY
curl -sS -X POST https://ridewithgps.com/api/v1/auth_tokens.json \
  -H "x-rwgps-api-key: $RW_KEY" \
  -H "content-type: application/json" \
  -d "{\"user\":{\"email\":\"$RW_EMAIL\",\"password\":\"$RW_PASS\"}}"
unset RW_PASS
```

`read -rs` keeps the password out of shell history. The response carries the
`auth_token`; it is long-lived, so this is a one-time step.

The Worker authenticates with the `x-rwgps-api-key` / `x-rwgps-auth-token`
header pair. OAuth is also supported by RideWithGPS and would avoid storing a
long-lived token, but it needs a browser redirect flow that buys nothing for a
single-user tool.

```
npm install
wrangler secret put RWGPS_API_KEY
wrangler secret put RWGPS_AUTH_TOKEN
wrangler secret put PROXY_TOKEN     # any long random string; the device sends it
npm run deploy
```

`PROXY_TOKEN` stops the Worker being an open proxy onto your RideWithGPS
account. Generate one with `openssl rand -hex 32`.

Secrets are never committed — `wrangler secret` stores them with Cloudflare.

## Endpoints

All require `x-proxy-token` (or `?token=`).

| Endpoint | Returns |
|---|---|
| `GET /routes?limit=20` | JSON list of your recent routes |
| `GET /route/{id}/meta` | JSON manifest: name, point count, chunk count, cue sheet |
| `GET /route/{id}/points/{n}` | base64 text, 10 bytes per point decoded |

## Tuning

In `wrangler.toml`:

- `CHUNK_POINTS` (400) — 4 kB raw, ~5.4 kB after base64. Connect IQ has no
  binary response type, so chunks travel as base64 text and pay 33% inflation;
  the device also needs roughly twice the payload in memory while decoding.
  Lower it if a real device returns -402.
- `SIMPLIFY_TOLERANCE_M` (8) — Douglas–Peucker tolerance. The device decimates
  again for its render window; this is about download size without losing
  corners.

## Tests

```
npm test
```

Covers turn mapping (including that "Slight Left" does not collapse to "Left",
and that non-turn course points are dropped rather than shown), coordinate
round-tripping, elevation clamping rather than wrapping, and that simplification
survives a 20,000-point route without blowing the stack.

## Not yet verified

The RideWithGPS response field names are handled defensively (`y`/`lat`,
`x`/`lng`/`lon`, `t`/`type`) because they have **not been checked against a live
account**. First real call may need adjustment — that is the main thing to watch
on first deploy.
