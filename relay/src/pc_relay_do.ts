import {
  constantTimeEqual,
  extractBearerToken,
  isValidBase64Url,
  isValidSessionCode,
  isValidSha256Hex,
  isValidUuidV4,
  readBoundedJson,
  sha256Hex,
} from "./crypto.js";
import {
  ActivePairRecord,
  defaultCreateWebSocketPair,
  defaultWebSocketResponse,
  Env,
  InMemoryPresenceEnvelope,
  jsonResponse,
  MAX_CIPHERTEXT_BYTES,
  MAX_REVOKED_PAIR_HISTORY,
  MIN_CIPHERTEXT_BYTES,
  PC_BACKOFF_STEPS_MS,
  PC_PAIR_WINDOW_MAX,
  PC_PAIR_WINDOW_MS,
  PcRateLimitRecord,
  PRESENCE_TTL_MS,
} from "./types.js";

const KEY_HOST_SECRET_HASH = "host_secret_hash";
const KEY_ACTIVE_PAIR = "active_pair";
const KEY_REVOKED_PAIRS = "revoked_pairs";
const KEY_PAIR_RATE = "pair_rate";

/**
 * Per-PC Durable Object (keyed by `pc_host_id`).
 *
 * Persistence policy:
 * - Persistent storage holds ONLY host/pair authentication token hashes,
 *   revoked pair history, and persistent pairing rate-limit/backoff counters.
 * - Encrypted playback presence envelopes live STRICTLY in memory for at most
 *   90 seconds (PRESENCE_TTL_MS) and are never written to durable storage.
 */
export class PcRelayDO {
  private readonly state: DurableObjectState;
  private readonly env: Env;
  private latestPresence: InMemoryPresenceEnvelope | null = null;
  private lastSeq = 0;
  private readonly pcSockets = new Map<WebSocket, string>();

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
  }

  private now(): number {
    return this.env.__hooks?.now ? this.env.__hooks.now() : Date.now();
  }

  private createWebSocketPair(): [WebSocket, WebSocket] {
    return this.env.__hooks?.createWebSocketPair
      ? this.env.__hooks.createWebSocketPair()
      : defaultCreateWebSocketPair();
  }

  private webSocketResponse(client: WebSocket): Response {
    return this.env.__hooks?.webSocketResponse
      ? this.env.__hooks.webSocketResponse(client)
      : defaultWebSocketResponse(client);
  }

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const path = url.pathname;

    if (req.method === "POST" && path === "/internal/pair/begin") {
      return this.handlePairBegin(req);
    }
    if (req.method === "POST" && path === "/internal/pair/fail") {
      return this.handlePairFail(req);
    }
    if (req.method === "POST" && path === "/internal/pair/commit") {
      return this.handlePairCommit(req);
    }
    if (req.method === "GET" && path === "/pc") {
      return this.handlePcWebSocket(req, url);
    }

    const presenceMatch = /^\/pairs\/([^/]+)\/presence$/.exec(path);
    if (presenceMatch) {
      const pairId = presenceMatch[1]!;
      if (!isValidUuidV4(pairId)) {
        return jsonResponse({ error: "invalid_pair_id" }, 400);
      }
      if (req.method === "PUT") {
        return this.handlePresencePut(req, pairId);
      }
      if (req.method === "DELETE") {
        return this.handlePresenceDelete(req, pairId);
      }
      return jsonResponse({ error: "method_not_allowed" }, 405);
    }

    const pairMatch = /^\/pairs\/([^/]+)$/.exec(path);
    if (pairMatch) {
      const pairId = pairMatch[1]!;
      if (!isValidUuidV4(pairId)) {
        return jsonResponse({ error: "invalid_pair_id" }, 400);
      }
      if (req.method === "DELETE") {
        return this.handlePairRevoke(req, pairId);
      }
      return jsonResponse({ error: "method_not_allowed" }, 405);
    }

    return jsonResponse({ error: "not_found" }, 404);
  }

  async alarm(): Promise<void> {
    if (!this.latestPresence) return;
    const ageMs = this.now() - this.latestPresence.received_at;
    if (ageMs >= PRESENCE_TTL_MS || ageMs < 0) {
      const pairId = this.latestPresence.pair_id;
      this.latestPresence = null;
      this.broadcastToPc({ t: "clear", pair_id: pairId }, pairId);
    } else {
      await this.state.storage.setAlarm(this.latestPresence.received_at + PRESENCE_TTL_MS);
    }
  }

  private async verifyOrInitHostSecret(pcHostSecret: string, allowInit: boolean): Promise<boolean> {
    const incomingHash = await sha256Hex(pcHostSecret);
    const storedHash = await this.state.storage.get<string>(KEY_HOST_SECRET_HASH);
    if (storedHash === undefined) {
      if (!allowInit) return false;
      await this.state.storage.put(KEY_HOST_SECRET_HASH, incomingHash);
      return true;
    }
    return constantTimeEqual(incomingHash, storedHash);
  }

  private async handlePairBegin(req: Request): Promise<Response> {
    const parsed = await readBoundedJson(req);
    if (!parsed.ok) return jsonResponse({ error: parsed.error }, parsed.status);

    const pcHostSecret = parsed.data.pc_host_secret;
    const sessionCode = parsed.data.session_code;
    if (!isValidBase64Url(pcHostSecret, { exactBytes: 32 }) || !isValidSessionCode(sessionCode)) {
      return jsonResponse({ error: "invalid_request" }, 400);
    }

    const authed = await this.verifyOrInitHostSecret(pcHostSecret, true);
    if (!authed) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    const now = this.now();
    const rate = (await this.state.storage.get<PcRateLimitRecord>(KEY_PAIR_RATE)) ?? {
      window_start: now,
      window_count: 0,
      fail_streak: 0,
      backoff_until: 0,
      active_session_code: null,
    };

    if (now < rate.backoff_until) {
      return jsonResponse(
        { error: "rate_limited", retry_after_ms: rate.backoff_until - now },
        429,
      );
    }

    if (now - rate.window_start >= PC_PAIR_WINDOW_MS) {
      rate.window_start = now;
      rate.window_count = 0;
    }

    if (rate.window_count >= PC_PAIR_WINDOW_MAX) {
      const retryAfter = Math.max(1000, rate.window_start + PC_PAIR_WINDOW_MS - now);
      return jsonResponse({ error: "rate_limited", retry_after_ms: retryAfter }, 429);
    }

    const prevSessionCode =
      rate.active_session_code && rate.active_session_code !== sessionCode
        ? rate.active_session_code
        : null;

    rate.window_count += 1;
    rate.active_session_code = sessionCode;
    await this.state.storage.put(KEY_PAIR_RATE, rate);

    return jsonResponse({ ok: true, prev_session_code: prevSessionCode });
  }

  private async handlePairFail(req: Request): Promise<Response> {
    const parsed = await readBoundedJson(req);
    if (!parsed.ok) return jsonResponse({ error: parsed.error }, parsed.status);

    const sessionCode = parsed.data.session_code;
    const sessionClosed = parsed.data.session_closed === true;
    if (!isValidSessionCode(sessionCode)) {
      return jsonResponse({ error: "invalid_request" }, 400);
    }

    const now = this.now();
    const rate = (await this.state.storage.get<PcRateLimitRecord>(KEY_PAIR_RATE)) ?? {
      window_start: now,
      window_count: 0,
      fail_streak: 0,
      backoff_until: 0,
      active_session_code: null,
    };

    if (rate.active_session_code !== sessionCode && !sessionClosed) {
      return jsonResponse({ ok: true });
    }

    rate.fail_streak += 1;
    const stepIdx = Math.min(rate.fail_streak - 1, PC_BACKOFF_STEPS_MS.length - 1);
    const backoffMs = PC_BACKOFF_STEPS_MS[stepIdx]!;
    rate.backoff_until = Math.max(rate.backoff_until, now + backoffMs);
    if (sessionClosed && rate.active_session_code === sessionCode) {
      rate.active_session_code = null;
    }
    await this.state.storage.put(KEY_PAIR_RATE, rate);

    return jsonResponse({ ok: true, backoff_ms: backoffMs });
  }

  private async handlePairCommit(req: Request): Promise<Response> {
    const parsed = await readBoundedJson(req);
    if (!parsed.ok) return jsonResponse({ error: parsed.error }, parsed.status);

    const pcHostSecret = parsed.data.pc_host_secret;
    const pairId = parsed.data.pair_id;
    const phoneTokenHash = parsed.data.phone_token_hash;
    const sessionCode = parsed.data.session_code;

    if (
      !isValidBase64Url(pcHostSecret, { exactBytes: 32 }) ||
      !isValidUuidV4(pairId) ||
      !isValidSha256Hex(phoneTokenHash) ||
      !isValidSessionCode(sessionCode)
    ) {
      return jsonResponse({ error: "invalid_request" }, 400);
    }

    const authed = await this.verifyOrInitHostSecret(pcHostSecret, false);
    if (!authed) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    const now = this.now();
    let previousPairId: string | null = null;

    await this.state.storage.transaction(async (txn) => {
      const prevPair = await txn.get<ActivePairRecord | null>(KEY_ACTIVE_PAIR);
      const revoked = (await txn.get<string[]>(KEY_REVOKED_PAIRS)) ?? [];
      if (prevPair && prevPair.pair_id !== pairId) {
        previousPairId = prevPair.pair_id;
        if (!revoked.includes(prevPair.pair_id)) {
          revoked.push(prevPair.pair_id);
          while (revoked.length > MAX_REVOKED_PAIR_HISTORY) {
            revoked.shift();
          }
        }
        await txn.put(KEY_REVOKED_PAIRS, revoked);
      }

      const nextPair: ActivePairRecord = {
        pair_id: pairId,
        phone_token_hash: phoneTokenHash,
        created_at: now,
      };
      await txn.put(KEY_ACTIVE_PAIR, nextPair);

      const rate = (await txn.get<PcRateLimitRecord>(KEY_PAIR_RATE)) ?? {
        window_start: now,
        window_count: 0,
        fail_streak: 0,
        backoff_until: 0,
        active_session_code: null,
      };
      rate.fail_streak = 0;
      rate.backoff_until = 0;
      if (rate.active_session_code === sessionCode) {
        rate.active_session_code = null;
      }
      await txn.put(KEY_PAIR_RATE, rate);
    });

    // Clear any in-memory presence from the replaced pair immediately.
    this.latestPresence = null;
    this.lastSeq = 0;
    await this.state.storage.deleteAlarm();

    // Notify any connected PC socket about replacement so it switches cleanly.
    this.broadcastToPc({ t: "replaced", pair_id: pairId, prev_pair_id: previousPairId });
    for (const ws of Array.from(this.pcSockets.keys())) {
      try {
        ws.close(1000, "pair_replaced");
      } catch {
        // Ignore already-closed socket.
      }
    }
    this.pcSockets.clear();

    return jsonResponse({ ok: true, pair_id: pairId, prev_pair_id: previousPairId });
  }

  private async handlePcWebSocket(req: Request, url: URL): Promise<Response> {
    if (req.headers.get("upgrade")?.toLowerCase() !== "websocket") {
      return jsonResponse({ error: "upgrade_required" }, 426);
    }

    const token = extractBearerToken(req);
    if (!token || !(await this.verifyOrInitHostSecret(token, false))) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    const activePair = await this.state.storage.get<ActivePairRecord | null>(KEY_ACTIVE_PAIR);
    const expectedPairId = url.searchParams.get("pair_id");
    if (expectedPairId !== null && !isValidUuidV4(expectedPairId)) {
      return jsonResponse({ error: "invalid_pair_id" }, 400);
    }
    if (!activePair || (expectedPairId !== null && activePair.pair_id !== expectedPairId)) {
      return jsonResponse({ error: "pair_revoked" }, 410);
    }

    const [client, server] = this.createWebSocketPair();
    server.accept();

    // Single active PC WebSocket per host.
    for (const prev of Array.from(this.pcSockets.keys())) {
      try {
        prev.close(1000, "superseded");
      } catch {
        // Ignore.
      }
    }
    this.pcSockets.clear();
    this.pcSockets.set(server, activePair.pair_id);

    server.addEventListener("message", (event) => {
      if (event.data === "ping") {
        try {
          server.send("pong");
        } catch {
          // Ignore send failure on closing socket.
        }
      }
    });
    server.addEventListener("close", () => {
      this.pcSockets.delete(server);
    });
    server.addEventListener("error", () => {
      this.pcSockets.delete(server);
    });

    this.safeSend(server, { t: "ready", pair_id: activePair.pair_id });

    // Deliver cached presence ONLY if still strictly within the 90s TTL.
    if (this.latestPresence && this.latestPresence.pair_id === activePair.pair_id) {
      const ageMs = this.now() - this.latestPresence.received_at;
      if (ageMs >= PRESENCE_TTL_MS || ageMs < 0) {
        this.latestPresence = null;
        await this.state.storage.deleteAlarm();
      } else {
        this.safeSend(server, {
          t: "presence",
          pair_id: this.latestPresence.pair_id,
          v: 1,
          seq: this.latestPresence.seq,
          nonce: this.latestPresence.nonce,
          ct: this.latestPresence.ct,
          age_ms: ageMs,
          remaining_ttl_ms: PRESENCE_TTL_MS - ageMs,
        });
      }
    }

    return this.webSocketResponse(client);
  }

  private async handlePresencePut(req: Request, pairId: string): Promise<Response> {
    const authResult = await this.authenticatePhoneForActivePair(req, pairId);
    if (!authResult.ok) return authResult.response;

    const parsed = await readBoundedJson(req);
    if (!parsed.ok) return jsonResponse({ error: parsed.error }, parsed.status);

    const { v, seq, nonce, ct } = parsed.data;
    if (
      v !== 1 ||
      typeof seq !== "number" ||
      !Number.isSafeInteger(seq) ||
      seq <= 0 ||
      !isValidBase64Url(nonce, { exactBytes: 12 }) ||
      !isValidBase64Url(ct, { minBytes: MIN_CIPHERTEXT_BYTES, maxBytes: MAX_CIPHERTEXT_BYTES })
    ) {
      return jsonResponse({ error: "invalid_envelope" }, 400);
    }

    if (seq <= this.lastSeq) {
      return jsonResponse({ error: "stale_seq" }, 409);
    }

    const now = this.now();
    this.latestPresence = {
      pair_id: pairId,
      seq,
      nonce,
      ct,
      received_at: now,
    };
    this.lastSeq = seq;

    // Schedule memory-eviction alarm; ciphertext itself is never persisted.
    await this.state.storage.setAlarm(now + PRESENCE_TTL_MS);

    this.broadcastToPc(
      {
        t: "presence",
        pair_id: pairId,
        v: 1,
        seq,
        nonce,
        ct,
        age_ms: 0,
        remaining_ttl_ms: PRESENCE_TTL_MS,
      },
      pairId,
    );

    const pcConnected = Array.from(this.pcSockets.values()).some((id) => id === pairId);
    return jsonResponse({ ok: true, pc_connected: pcConnected });
  }

  private async handlePresenceDelete(req: Request, pairId: string): Promise<Response> {
    const authResult = await this.authenticatePhoneForActivePair(req, pairId);
    if (!authResult.ok) return authResult.response;

    if (this.latestPresence?.pair_id === pairId) {
      this.latestPresence = null;
      await this.state.storage.deleteAlarm();
    }
    this.broadcastToPc({ t: "clear", pair_id: pairId }, pairId);

    return jsonResponse({ ok: true });
  }

  private async handlePairRevoke(req: Request, pairId: string): Promise<Response> {
    const token = extractBearerToken(req);
    if (!token) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    const hostHash = await this.state.storage.get<string>(KEY_HOST_SECRET_HASH);
    if (hostHash === undefined) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    const activePair = await this.state.storage.get<ActivePairRecord | null>(KEY_ACTIVE_PAIR);
    const tokenHash = await sha256Hex(token);
    const isHost = constantTimeEqual(tokenHash, hostHash);

    // Only the currently active pair can be revoked; stale or unknown pair IDs
    // must never disturb the current pair's presence or PC socket.
    if (!activePair || activePair.pair_id !== pairId) {
      if (isHost) {
        return jsonResponse({ error: "pair_revoked" }, 410);
      }
      const revoked = (await this.state.storage.get<string[]>(KEY_REVOKED_PAIRS)) ?? [];
      if (revoked.includes(pairId)) {
        return jsonResponse({ error: "pair_revoked" }, 410);
      }
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    const isPhone = constantTimeEqual(tokenHash, activePair.phone_token_hash);
    if (!isHost && !isPhone) {
      return jsonResponse({ error: "unauthorized" }, 401);
    }

    let revokedActive = false;
    await this.state.storage.transaction(async (txn) => {
      const current = await txn.get<ActivePairRecord | null>(KEY_ACTIVE_PAIR);
      if (!current || current.pair_id !== pairId) {
        return;
      }
      revokedActive = true;
      const revoked = (await txn.get<string[]>(KEY_REVOKED_PAIRS)) ?? [];
      if (!revoked.includes(pairId)) {
        revoked.push(pairId);
        while (revoked.length > MAX_REVOKED_PAIR_HISTORY) {
          revoked.shift();
        }
        await txn.put(KEY_REVOKED_PAIRS, revoked);
      }
      await txn.put(KEY_ACTIVE_PAIR, null);
    });

    if (!revokedActive) {
      return jsonResponse({ error: "pair_revoked" }, 410);
    }

    if (this.latestPresence?.pair_id === pairId) {
      this.latestPresence = null;
      this.lastSeq = 0;
      await this.state.storage.deleteAlarm();
    }

    for (const [ws, socketPairId] of Array.from(this.pcSockets.entries())) {
      if (socketPairId !== pairId) continue;
      this.safeSend(ws, { t: "revoked", pair_id: pairId });
      try {
        ws.close(4410, "revoked");
      } catch {
        // Ignore.
      }
      this.pcSockets.delete(ws);
    }

    return jsonResponse({ ok: true, revoked: true });
  }

  private async authenticatePhoneForActivePair(
    req: Request,
    pairId: string,
  ): Promise<{ ok: true; pair: ActivePairRecord } | { ok: false; response: Response }> {
    const token = extractBearerToken(req);
    if (!token) {
      return { ok: false, response: jsonResponse({ error: "unauthorized" }, 401) };
    }

    const hostHash = await this.state.storage.get<string>(KEY_HOST_SECRET_HASH);
    if (hostHash === undefined) {
      return { ok: false, response: jsonResponse({ error: "unauthorized" }, 401) };
    }

    const activePair = await this.state.storage.get<ActivePairRecord | null>(KEY_ACTIVE_PAIR);
    if (!activePair || activePair.pair_id !== pairId) {
      return { ok: false, response: jsonResponse({ error: "pair_revoked" }, 410) };
    }

    const tokenHash = await sha256Hex(token);
    if (!constantTimeEqual(tokenHash, activePair.phone_token_hash)) {
      return { ok: false, response: jsonResponse({ error: "unauthorized" }, 401) };
    }

    return { ok: true, pair: activePair };
  }

  private broadcastToPc(payload: Record<string, unknown>, onlyPairId?: string): void {
    for (const [ws, socketPairId] of Array.from(this.pcSockets.entries())) {
      if (onlyPairId !== undefined && socketPairId !== onlyPairId) continue;
      this.safeSend(ws, payload);
    }
  }

  private safeSend(ws: WebSocket, payload: Record<string, unknown>): void {
    try {
      ws.send(JSON.stringify(payload));
    } catch {
      this.pcSockets.delete(ws);
    }
  }
}
