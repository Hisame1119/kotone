# Kotone Listen Together Relay

Cloudflare Workers + Durable Objects relay and invitation page for Kotone PC Edition's Listen together ("Jam") feature. This Worker is completely separate from `relay/` (the iOS-to-PC Discord Presence relay).

## Privacy & Retention

- **In-memory only**: Room state (member list, display names, queue metadata, playback state, heartbeat ticks, and guest permission flags) lives strictly in Durable Object memory (`JamRoomDO`) and is never written to persistent storage.
- **Immediate cleanup**: Ending a room (`{"t":"end"}`) immediately broadcasts `{"t":"ended"}`, closes all sockets, and clears all in-memory room state.
- **Empty-room grace & idle cap**: If everyone disconnects without ending the room, in-memory state is kept for up to **3 minutes** (best-effort; runtime eviction may clear it sooner) so a solo listener can reconnect, then cleared automatically. Rooms also end automatically after **6 hours** without room activity (keepalive pings do not extend the idle timer).
- **No observability log retention**: `wrangler.toml` sets `[observability] enabled = false`, and Worker code never logs request URLs, room codes, display names, or message payloads.
- **No audio or account data**: Each listener streams audio directly from YouTube Music on their own PC.

## Endpoints

| Method & Path | Purpose |
| :--- | :--- |
| `GET /v1/health` | Health check (`200 {"ok":true}`) |
| `WS /jam/:code?create=0\|1&name=<name>&v=1` | Join or create a Listen together room (`JamRoomDO`) |
| `GET /jam/?c=:code` (also `/jam`, `/jam/index.html`, `/jam/:code`) | Bilingual (JA/EN) invitation page that launches `kotone://jam/:code` on Windows/Linux and explains Kotone when not installed |

## Limits

- **Room size**: up to **16** concurrent members (`error: full` when exceeded)
- **Message size**: up to **512 KiB** UTF-8 text frame (oversized or binary frames close with WebSocket `1009`)
- **Per-isolate IP rate limits** (best-effort): **30** WebSocket connects/min/IP (`429`), **60** invite page requests/min/IP (`429`)
- **Per-socket message rate limits**:
  - `end`, `bye`, and `control`: exempt
  - Host `state` / `tick`: **60** messages / 10 seconds (excess `state` is coalesced so the latest state is always delivered after the window resets)
  - Guest `req`: **20** messages / 10 seconds (`error: rate` when exceeded)
  - `ping` / `{"t":"ping"}`: **60** / minute (separate bucket)
- **Unresponsive sockets**: swept every **30 seconds**; sockets silent for **90 seconds** are closed (`1001`) and trigger host promotion if needed.

## Development

```bash
cd jam-relay
npm install
npm run typecheck
npm test
npm run dev      # local wrangler dev (default http://127.0.0.1:8787)
```

To test locally with two Kotone PC instances, start `npm run dev` and launch two PC instances with `YTM_JAM_SERVER=ws://127.0.0.1:8787` and distinct `YTM_DATA_DIR` paths.

## Deployment (owner-approved manual steps only)

Do **not** deploy without the repository owner's explicit permission. After approval:

1. `cd jam-relay && npm ci && npm run typecheck && npm test`
2. `npm run deploy` (binds custom domain `kotone-jam.hisameria.com` on the existing Cloudflare account)
3. Verify `GET https://kotone-jam.hisameria.com/v1/health` returns `200 {"ok":true}`
4. Open `https://kotone-jam.hisameria.com/jam/?c=ABC234` on desktop and mobile browsers to confirm device-specific behavior and `kotone://jam/ABC234` launch on PC
5. Verify two PC app instances against `wss://kotone-jam.hisameria.com`
6. Recommended defense-in-depth: add a Cloudflare WAF Rate Limiting rule on `/jam/*`
