# Kotone Discord Presence Relay

Cloudflare Workers + Durable Objects relay that forwards end-to-end encrypted playback state from Kotone on iOS to the listener's own Kotone PC app so PC Kotone can display Discord Rich Presence without Discord account linking.

## Privacy & Retention

- **End-to-end encrypted**: Playback metadata (song title, artist, album, cover art URL, playback progress) is encrypted between the paired iPhone/iPad and PC with `ChaCha20-Poly1305`. The relay cannot decrypt or read track metadata.
- **In-memory only for playback**: The latest encrypted envelope is held strictly in Durable Object memory for at most **90 seconds** (cleared immediately on pause/stop/unpair or by the 90-second alarm) and is never written to persistent storage.
- **Minimal durable state**: Per-PC Durable Object storage (`PcRelayDO`) keeps only the host secret SHA-256 hash, the single active pair's ID and phone token SHA-256 hash, a bounded list of revoked pair IDs, and persistent pairing rate-limit/backoff counters.
- **Ephemeral pairing**: Pairing sessions (`PairingSessionDO`) live only in memory for up to 5 minutes, are single-use, enforce IP-independent hard caps (5 `GET` fetches, 3 `POST /exchange` attempts), and are deleted immediately on completion, expiry, or exhaustion.

## Endpoints

| Method & Path | Caller | Auth | Purpose |
| :--- | :--- | :--- | :--- |
| `GET /v1/health` | Any | None | Health check |
| `WS /v1/pair/host?code=<4ch>` | PC | `pc_host_secret` (register frame) | Wait for an iOS pairing handshake (5-min TTL) |
| `GET /v1/pair/:session_code` | iOS | None (rate-limited) | Fetch pairing challenge `{ salt, B }` |
| `POST /v1/pair/:session_code/exchange` | iOS | None (rate-limited) | Submit `{ A, M1 }`, receive `{ M2, wrap_nonce, wrap_ct }` |
| `WS /v1/hosts/:pc_host_id/pc` | PC | `Bearer <pc_host_secret>` | Receive live encrypted presence, clears, and revocations |
| `PUT /v1/hosts/:pc_host_id/pairs/:pair_id/presence` | iOS | `Bearer <phone_token>` | Publish encrypted presence envelope (<= 4 KB, monotonic `seq`) |
| `DELETE /v1/hosts/:pc_host_id/pairs/:pair_id/presence` | iOS | `Bearer <phone_token>` | Clear active presence immediately |
| `DELETE /v1/hosts/:pc_host_id/pairs/:pair_id` | PC / iOS | `Bearer <pc_host_secret>` or `Bearer <phone_token>` | Revoke the active pair from either side |

## Development & Deployment

```bash
cd relay
npm install
npm run typecheck
npm test
npm run dev      # local wrangler dev (default http://127.0.0.1:8787)
npm run deploy   # deploy to Cloudflare Workers (owner account)
```

`wrangler.toml` binds the custom domain `presence.kotone.hisameria.com` (`custom_domain = true`). After deploying, verify `GET https://presence.kotone.hisameria.com/v1/health` returns `200 {"ok":true}`, and optionally configure a Cloudflare WAF Rate Limiting rule on `/v1/pair/*` as defense-in-depth alongside the Worker and Durable Object rate limits.
