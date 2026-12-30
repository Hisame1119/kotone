import { renderInvitePage } from "./invite_page.js";
import { JamRoomDO } from "./jam_room_do.js";
import {
  defaultCreateWebSocketPair,
  defaultWebSocketResponse,
  Env,
  IP_INVITE_LIMIT_PER_MIN,
  IP_RATE_WINDOW_MS,
  IP_WS_LIMIT_PER_MIN,
  jsonResponse,
  MAX_TRACKED_IPS,
  normalizeRoomCode,
} from "./types.js";

export { JamRoomDO };

interface IpBucket {
  windowStart: number;
  count: number;
}

const ipWsBuckets = new Map<string, IpBucket>();
const ipInviteBuckets = new Map<string, IpBucket>();

/** Resets per-isolate IP rate-limit buckets (for unit tests). */
export function resetIpRateLimitsForTests(): void {
  ipWsBuckets.clear();
  ipInviteBuckets.clear();
}

/**
 * Best-effort per-isolate IP rate limiter matching `relay/src/index.ts`.
 * Deploy Cloudflare WAF Rate Limiting on `/jam/*` as defense-in-depth.
 */
function checkIpRateLimit(
  buckets: Map<string, IpBucket>,
  req: Request,
  now: number,
  limit: number,
): boolean {
  const ip =
    req.headers.get("cf-connecting-ip") ??
    req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ??
    "unknown";

  if (buckets.size >= MAX_TRACKED_IPS) {
    for (const [key, bucket] of buckets) {
      if (now - bucket.windowStart >= IP_RATE_WINDOW_MS) {
        buckets.delete(key);
      }
    }
    if (buckets.size >= MAX_TRACKED_IPS) {
      const oldest = buckets.keys().next().value;
      if (oldest !== undefined) buckets.delete(oldest);
    }
  }

  const bucket = buckets.get(ip);
  if (!bucket || now - bucket.windowStart >= IP_RATE_WINDOW_MS) {
    buckets.set(ip, { windowStart: now, count: 1 });
    return true;
  }
  if (bucket.count >= limit) {
    return false;
  }
  bucket.count += 1;
  return true;
}

function rejectInvalidRoomWs(env: Env): Response {
  const [client, server] = env.__hooks?.createWebSocketPair
    ? env.__hooks.createWebSocketPair()
    : defaultCreateWebSocketPair();
  server.accept();
  try {
    server.send(JSON.stringify({ t: "error", code: "not_found" }));
    server.close(1000, "not_found");
  } catch {
    // Ignore closing race.
  }
  return env.__hooks?.webSocketResponse
    ? env.__hooks.webSocketResponse(client)
    : defaultWebSocketResponse(client);
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const now = env.__hooks?.now ? env.__hooks.now() : Date.now();
    const url = new URL(req.url);
    const path = url.pathname;

    if (req.method === "OPTIONS") {
      return jsonResponse({ error: "method_not_allowed" }, 405);
    }

    if (req.method === "GET" && path === "/v1/health") {
      return jsonResponse({ ok: true });
    }

    if (req.method !== "GET") {
      return jsonResponse({ error: "method_not_allowed" }, 405);
    }

    const isWsUpgrade = req.headers.get("upgrade")?.toLowerCase() === "websocket";

    // WebSocket room route: GET /jam/<CODE>?create=<0|1>&name=<name>&v=1
    const wsMatch = /^\/jam\/([^/]+)\/?$/.exec(path);
    if (isWsUpgrade && wsMatch) {
      if (!checkIpRateLimit(ipWsBuckets, req, now, IP_WS_LIMIT_PER_MIN)) {
        return jsonResponse({ error: "rate_limited" }, 429);
      }
      const rawCode = decodeURIComponentSafe(wsMatch[1]!);
      const code = normalizeRoomCode(rawCode);
      if (!code) {
        // Accept and send structured `not_found` error so the PC client stops retrying immediately.
        return rejectInvalidRoomWs(env);
      }
      const stub = env.JAM_ROOMS.get(env.JAM_ROOMS.idFromName(code));
      const doUrl = new URL("https://internal/room");
      doUrl.searchParams.set("code", code);
      const createParam = url.searchParams.get("create");
      if (createParam !== null) doUrl.searchParams.set("create", createParam);
      const nameParam = url.searchParams.get("name");
      if (nameParam !== null) doUrl.searchParams.set("name", nameParam);
      const versionParam = url.searchParams.get("v");
      if (versionParam !== null) doUrl.searchParams.set("v", versionParam);
      return stub.fetch(new Request(doUrl.toString(), { headers: req.headers }));
    }

    // Invitation page routes: /jam, /jam/, /jam/index.html, /jam/<CODE>
    if (path === "/jam" || path === "/jam/" || path === "/jam/index.html") {
      if (!checkIpRateLimit(ipInviteBuckets, req, now, IP_INVITE_LIMIT_PER_MIN)) {
        return new Response("Too Many Requests", {
          status: 429,
          headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" },
        });
      }
      return renderInvitePage(req, url.searchParams.get("c"), env.__hooks);
    }

    if (!isWsUpgrade && wsMatch) {
      if (!checkIpRateLimit(ipInviteBuckets, req, now, IP_INVITE_LIMIT_PER_MIN)) {
        return new Response("Too Many Requests", {
          status: 429,
          headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" },
        });
      }
      const rawCode = decodeURIComponentSafe(wsMatch[1]!);
      return renderInvitePage(req, rawCode, env.__hooks);
    }

    return jsonResponse({ error: "not_found" }, 404);
  },
};

function decodeURIComponentSafe(value: string): string {
  try {
    return decodeURIComponent(value);
  } catch {
    return value;
  }
}
