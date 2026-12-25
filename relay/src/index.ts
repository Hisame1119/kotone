import { isValidSessionCode, isValidUuidV4, readBoundedText } from "./crypto.js";
import { PairingSessionDO } from "./pairing_do.js";
import { PcRelayDO } from "./pc_relay_do.js";
import {
  defaultSleep,
  Env,
  IP_PAIR_LIMIT_PER_MIN,
  IP_PAIR_WINDOW_MS,
  jsonResponse,
  MAX_BODY_BYTES,
  PAIRING_MIN_FAIL_DELAY_MS,
} from "./types.js";

export { PairingSessionDO, PcRelayDO };

interface IpBucket {
  windowStart: number;
  count: number;
}

const ipPairingBuckets = new Map<string, IpBucket>();
const MAX_TRACKED_IPS = 4096;

/** Resets in-isolate IP rate-limit buckets (for unit tests). */
export function resetIpRateLimitsForTests(): void {
  ipPairingBuckets.clear();
}

function checkIpPairingRateLimit(req: Request, now: number): boolean {
  const ip =
    req.headers.get("cf-connecting-ip") ??
    req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ??
    "unknown";

  if (ipPairingBuckets.size >= MAX_TRACKED_IPS) {
    for (const [key, bucket] of ipPairingBuckets) {
      if (now - bucket.windowStart >= IP_PAIR_WINDOW_MS) {
        ipPairingBuckets.delete(key);
      }
    }
    if (ipPairingBuckets.size >= MAX_TRACKED_IPS) {
      const oldest = ipPairingBuckets.keys().next().value;
      if (oldest !== undefined) ipPairingBuckets.delete(oldest);
    }
  }

  const bucket = ipPairingBuckets.get(ip);
  if (!bucket || now - bucket.windowStart >= IP_PAIR_WINDOW_MS) {
    ipPairingBuckets.set(ip, { windowStart: now, count: 1 });
    return true;
  }
  if (bucket.count >= IP_PAIR_LIMIT_PER_MIN) {
    return false;
  }
  bucket.count += 1;
  return true;
}

export default {
  async fetch(req: Request, env: Env): Promise<Response> {
    const now = env.__hooks?.now ? env.__hooks.now() : Date.now();
    const url = new URL(req.url);
    const path = url.pathname;

    // Disallow browser CORS preflight; native clients only.
    if (req.method === "OPTIONS") {
      return jsonResponse({ error: "method_not_allowed" }, 405);
    }

    let bufferedBody: string | null = null;
    if (req.method === "POST" || req.method === "PUT") {
      const read = await readBoundedText(req, MAX_BODY_BYTES);
      if (!read.ok) {
        return jsonResponse({ error: read.error }, read.status);
      }
      bufferedBody = read.text;
    }

    if (req.method === "GET" && path === "/v1/health") {
      return jsonResponse({ ok: true });
    }

    // Pairing routes: IP rate-limited at Worker entry.
    if (path === "/v1/pair/host" || path.startsWith("/v1/pair/")) {
      if (!checkIpPairingRateLimit(req, now)) {
        return jsonResponse({ error: "rate_limited" }, 429);
      }
    }

    if (req.method === "GET" && path === "/v1/pair/host") {
      const code = url.searchParams.get("code");
      if (!isValidSessionCode(code)) {
        return jsonResponse({ error: "invalid_session_code" }, 400);
      }
      const stub = env.PAIRING_SESSIONS.get(env.PAIRING_SESSIONS.idFromName(code));
      const doUrl = new URL(req.url);
      doUrl.pathname = "/host";
      return stub.fetch(new Request(doUrl.toString(), req));
    }

    const pairGetMatch = /^\/v1\/pair\/([^/]+)$/.exec(path);
    if (pairGetMatch && req.method === "GET") {
      const code = pairGetMatch[1]!;
      if (!isValidSessionCode(code)) {
        // Uniform 404 prevents code-format / availability oracle.
        return jsonResponse({ error: "pairing_unavailable" }, 404);
      }
      const stub = env.PAIRING_SESSIONS.get(env.PAIRING_SESSIONS.idFromName(code));
      return stub.fetch("https://internal/challenge", { method: "GET" });
    }

    const pairExchangeMatch = /^\/v1\/pair\/([^/]+)\/exchange$/.exec(path);
    if (pairExchangeMatch && req.method === "POST") {
      const code = pairExchangeMatch[1]!;
      if (!isValidSessionCode(code)) {
        // Uniform 403 + minimum delay prevents session-code enumeration on exchange.
        const sleep = env.__hooks?.sleep ?? defaultSleep;
        await sleep(PAIRING_MIN_FAIL_DELAY_MS);
        return jsonResponse({ error: "pairing_failed" }, 403);
      }
      const stub = env.PAIRING_SESSIONS.get(env.PAIRING_SESSIONS.idFromName(code));
      const headers = new Headers(req.headers);
      return stub.fetch("https://internal/exchange", {
        method: "POST",
        headers,
        body: bufferedBody ?? "",
      });
    }

    // Host / pair operational routes -> PcRelayDO(pc_host_id).
    const pcWsMatch = /^\/v1\/hosts\/([^/]+)\/pc$/.exec(path);
    if (pcWsMatch && req.method === "GET") {
      const hostId = pcWsMatch[1]!;
      if (!isValidUuidV4(hostId)) {
        return jsonResponse({ error: "invalid_host_id" }, 400);
      }
      const stub = env.PC_RELAYS.get(env.PC_RELAYS.idFromName(hostId));
      const doUrl = new URL(req.url);
      doUrl.pathname = "/pc";
      return stub.fetch(new Request(doUrl.toString(), req));
    }

    const presenceMatch = /^\/v1\/hosts\/([^/]+)\/pairs\/([^/]+)\/presence$/.exec(path);
    if (presenceMatch && (req.method === "PUT" || req.method === "DELETE")) {
      const hostId = presenceMatch[1]!;
      const pairId = presenceMatch[2]!;
      if (!isValidUuidV4(hostId) || !isValidUuidV4(pairId)) {
        return jsonResponse({ error: "invalid_identifier" }, 400);
      }
      const stub = env.PC_RELAYS.get(env.PC_RELAYS.idFromName(hostId));
      const doUrl = new URL(req.url);
      doUrl.pathname = `/pairs/${pairId}/presence`;
      const headers = new Headers(req.headers);
      return stub.fetch(doUrl.toString(), {
        method: req.method,
        headers,
        ...(req.method === "PUT" ? { body: bufferedBody ?? "" } : {}),
      });
    }

    const revokeMatch = /^\/v1\/hosts\/([^/]+)\/pairs\/([^/]+)$/.exec(path);
    if (revokeMatch && req.method === "DELETE") {
      const hostId = revokeMatch[1]!;
      const pairId = revokeMatch[2]!;
      if (!isValidUuidV4(hostId) || !isValidUuidV4(pairId)) {
        return jsonResponse({ error: "invalid_identifier" }, 400);
      }
      const stub = env.PC_RELAYS.get(env.PC_RELAYS.idFromName(hostId));
      const doUrl = new URL(req.url);
      doUrl.pathname = `/pairs/${pairId}`;
      return stub.fetch(new Request(doUrl.toString(), req));
    }

    return jsonResponse({ error: "not_found" }, 404);
  },
};
