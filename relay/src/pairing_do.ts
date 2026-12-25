import {
  isValidBase64Url,
  isValidSessionCode,
  isValidSha256Hex,
  isValidUuidV4,
  readBoundedJson,
} from "./crypto.js";
import {
  defaultCreateWebSocketPair,
  defaultSleep,
  defaultWebSocketResponse,
  Env,
  jsonResponse,
  PAIRING_EXCHANGE_TIMEOUT_MS,
  PAIRING_MAX_EXCHANGES,
  PAIRING_MAX_GETS,
  PAIRING_MIN_FAIL_DELAY_MS,
  PAIRING_TTL_MS,
} from "./types.js";

interface PendingExchange {
  resolve: (result: { ok: true; body: Record<string, unknown> } | { ok: false }) => void;
  timer: ReturnType<typeof setTimeout>;
}

interface ActivePairingSession {
  pcHostId: string;
  pcHostSecret: string;
  sessionCode: string;
  salt: string;
  B: string;
  expiresAt: number;
  getCount: number;
  exchangeCount: number;
  pcWs: WebSocket;
  pending: PendingExchange | null;
}

/**
 * Ephemeral in-memory pairing rendezvous Durable Object (keyed by 4-char `session_code`).
 *
 * Security invariants:
 * - Zero persistent storage of pairing material (`salt`, `B`, `A`, `M1`, `M2`, `wrap_ct`).
 * - Hard per-session limits independent of client IP: max 5 GET fetches, max 3 exchange attempts,
 *   5-minute TTL, single-use (destroyed immediately upon commit or exhaustion).
 * - Uniform error responses (`404 pairing_unavailable` on GET, `403 pairing_failed` with >=150ms
 *   floor on POST /exchange) to prevent enumeration oracles.
 */
export class PairingSessionDO {
  private readonly state: DurableObjectState;
  private readonly env: Env;
  private session: ActivePairingSession | null = null;

  constructor(state: DurableObjectState, env: Env) {
    this.state = state;
    this.env = env;
  }

  private now(): number {
    return this.env.__hooks?.now ? this.env.__hooks.now() : Date.now();
  }

  private sleep(ms: number): Promise<void> {
    return this.env.__hooks?.sleep ? this.env.__hooks.sleep(ms) : defaultSleep(ms);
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

    if (req.method === "GET" && path === "/host") {
      return this.handleHostWebSocket(req, url);
    }
    if (req.method === "GET" && path === "/challenge") {
      return this.handleChallengeGet();
    }
    if (req.method === "POST" && path === "/exchange") {
      return this.handleExchangePost(req);
    }
    if (req.method === "POST" && path === "/internal/cancel") {
      await this.destroySession("replaced", true);
      return jsonResponse({ ok: true });
    }

    return jsonResponse({ error: "not_found" }, 404);
  }

  async alarm(): Promise<void> {
    if (this.session && this.now() >= this.session.expiresAt) {
      await this.destroySession("expired", true);
    }
  }

  private async handleHostWebSocket(req: Request, url: URL): Promise<Response> {
    if (req.headers.get("upgrade")?.toLowerCase() !== "websocket") {
      return jsonResponse({ error: "upgrade_required" }, 426);
    }
    const expectedCode = url.searchParams.get("code");
    if (!isValidSessionCode(expectedCode)) {
      return jsonResponse({ error: "invalid_session_code" }, 400);
    }

    if (this.session && this.now() >= this.session.expiresAt) {
      await this.destroySession("expired", true);
    }

    const [client, server] = this.createWebSocketPair();
    server.accept();

    if (this.session) {
      this.safeSend(server, { t: "error", code: "code_taken" });
      try {
        server.close(4409, "code_taken");
      } catch {
        // Ignore.
      }
      return this.webSocketResponse(client);
    }

    let registered = false;
    const registerTimer = setTimeout(() => {
      if (!registered) {
        this.safeSend(server, { t: "error", code: "register_timeout" });
        try {
          server.close(4408, "register_timeout");
        } catch {
          // Ignore.
        }
      }
    }, 10_000);

    server.addEventListener("message", (event) => {
      if (typeof event.data !== "string") return;
      if (event.data === "ping") {
        try {
          server.send("pong");
        } catch {
          // Ignore.
        }
        return;
      }
      if (event.data.length > 8192) {
        try {
          server.close(1009, "too_large");
        } catch {
          // Ignore.
        }
        return;
      }
      let msg: Record<string, unknown>;
      try {
        const parsed: unknown = JSON.parse(event.data);
        if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) return;
        msg = parsed as Record<string, unknown>;
      } catch {
        return;
      }

      if (!registered) {
        if (msg.t !== "register") {
          this.safeSend(server, { t: "error", code: "expected_register" });
          try {
            server.close(4400, "expected_register");
          } catch {
            // Ignore.
          }
          return;
        }
        registered = true;
        clearTimeout(registerTimer);
        void this.handleHostRegister(server, expectedCode, msg);
        return;
      }

      if (msg.t === "accept") {
        void this.handleHostAccept(server, msg);
      } else if (msg.t === "reject") {
        void this.handleHostReject(server);
      }
    });

    server.addEventListener("close", () => {
      clearTimeout(registerTimer);
      if (this.session && this.session.pcWs === server) {
        void this.destroySession("host_disconnected", false);
      }
    });

    server.addEventListener("error", () => {
      clearTimeout(registerTimer);
      if (this.session && this.session.pcWs === server) {
        void this.destroySession("host_error", false);
      }
    });

    return this.webSocketResponse(client);
  }

  private async handleHostRegister(
    ws: WebSocket,
    expectedCode: string,
    msg: Record<string, unknown>,
  ): Promise<void> {
    const pcHostId = msg.pc_host_id;
    const pcHostSecret = msg.pc_host_secret;
    const sessionCode = msg.session_code;
    const salt = msg.salt;
    const B = msg.B;

    if (
      !isValidUuidV4(pcHostId) ||
      !isValidBase64Url(pcHostSecret, { exactBytes: 32 }) ||
      sessionCode !== expectedCode ||
      !isValidBase64Url(salt, { exactBytes: 16 }) ||
      !isValidBase64Url(B, { exactBytes: 384 })
    ) {
      this.safeSend(ws, { t: "error", code: "invalid_register" });
      try {
        ws.close(4400, "invalid_register");
      } catch {
        // Ignore.
      }
      return;
    }

    if (this.session && this.now() < this.session.expiresAt) {
      this.safeSend(ws, { t: "error", code: "code_taken" });
      try {
        ws.close(4409, "code_taken");
      } catch {
        // Ignore.
      }
      return;
    }

    const pcStub = this.env.PC_RELAYS.get(this.env.PC_RELAYS.idFromName(pcHostId));
    const beginRes = await pcStub.fetch("https://internal/internal/pair/begin", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ pc_host_secret: pcHostSecret, session_code: sessionCode }),
    });

    if (!beginRes.ok) {
      let body: Record<string, unknown> = {};
      try {
        body = (await beginRes.json()) as Record<string, unknown>;
      } catch {
        // Ignore.
      }
      const code =
        beginRes.status === 429
          ? "rate_limited"
          : beginRes.status === 401
            ? "unauthorized"
            : "register_failed";
      this.safeSend(ws, {
        t: "error",
        code,
        ...(typeof body.retry_after_ms === "number" ? { retry_after_ms: body.retry_after_ms } : {}),
      });
      try {
        ws.close(4400 + (beginRes.status % 100), code);
      } catch {
        // Ignore.
      }
      return;
    }

    const beginData = (await beginRes.json()) as { prev_session_code?: string | null };
    if (
      typeof beginData.prev_session_code === "string" &&
      isValidSessionCode(beginData.prev_session_code) &&
      beginData.prev_session_code !== sessionCode
    ) {
      const prevStub = this.env.PAIRING_SESSIONS.get(
        this.env.PAIRING_SESSIONS.idFromName(beginData.prev_session_code),
      );
      await prevStub.fetch("https://internal/internal/cancel", { method: "POST" });
    }

    if (this.session && this.now() < this.session.expiresAt) {
      this.safeSend(ws, { t: "error", code: "code_taken" });
      try {
        ws.close(4409, "code_taken");
      } catch {
        // Ignore.
      }
      return;
    }

    const expiresAt = this.now() + PAIRING_TTL_MS;
    this.session = {
      pcHostId,
      pcHostSecret,
      sessionCode,
      salt,
      B,
      expiresAt,
      getCount: 0,
      exchangeCount: 0,
      pcWs: ws,
      pending: null,
    };
    await this.state.storage.setAlarm(expiresAt);

    this.safeSend(ws, {
      t: "registered",
      session_code: sessionCode,
      expires_in_ms: PAIRING_TTL_MS,
    });
  }

  private async handleChallengeGet(): Promise<Response> {
    if (!this.session) {
      return jsonResponse({ error: "pairing_unavailable" }, 404);
    }
    if (this.now() >= this.session.expiresAt) {
      await this.destroySession("expired", true);
      return jsonResponse({ error: "pairing_unavailable" }, 404);
    }

    this.session.getCount += 1;
    if (this.session.getCount > PAIRING_MAX_GETS) {
      const { pcHostId, sessionCode } = this.session;
      await this.destroySession("too_many_attempts", true);
      await this.recordPcPairFail(pcHostId, sessionCode, true);
      return jsonResponse({ error: "pairing_unavailable" }, 404);
    }

    return jsonResponse({ salt: this.session.salt, B: this.session.B });
  }

  private async handleExchangePost(req: Request): Promise<Response> {
    const startedAt = this.now();
    const failUniform = async (): Promise<Response> => {
      const elapsed = this.now() - startedAt;
      const wait = PAIRING_MIN_FAIL_DELAY_MS - elapsed;
      if (wait > 0) {
        await this.sleep(wait);
      }
      return jsonResponse({ error: "pairing_failed" }, 403);
    };

    const parsed = await readBoundedJson(req);
    if (!parsed.ok) {
      if (parsed.status === 413) {
        return jsonResponse({ error: parsed.error }, 413);
      }
      return failUniform();
    }

    const A = parsed.data.A;
    const M1 = parsed.data.M1;
    if (
      !isValidBase64Url(A, { exactBytes: 384 }) ||
      !isValidBase64Url(M1, { exactBytes: 32 })
    ) {
      return failUniform();
    }

    if (!this.session) {
      return failUniform();
    }
    if (this.now() >= this.session.expiresAt) {
      await this.destroySession("expired", true);
      return failUniform();
    }
    if (this.session.pending !== null || this.session.exchangeCount >= PAIRING_MAX_EXCHANGES) {
      return failUniform();
    }

    const active = this.session;
    active.exchangeCount += 1;

    const result = await new Promise<
      { ok: true; body: Record<string, unknown> } | { ok: false }
    >((resolve) => {
      const timer = setTimeout(() => {
        if (this.session === active && active.pending) {
          active.pending = null;
          const exhausted = active.exchangeCount >= PAIRING_MAX_EXCHANGES;
          void this.recordPcPairFail(active.pcHostId, active.sessionCode, exhausted);
          if (exhausted) {
            void this.destroySession("too_many_attempts", true);
          }
        }
        resolve({ ok: false });
      }, PAIRING_EXCHANGE_TIMEOUT_MS);

      active.pending = { resolve, timer };
      this.safeSend(active.pcWs, { t: "exchange", A, M1 });
    });

    if (!result.ok) {
      return failUniform();
    }
    return jsonResponse(result.body, 200);
  }

  private async handleHostAccept(ws: WebSocket, msg: Record<string, unknown>): Promise<void> {
    const active = this.session;
    if (!active || active.pcWs !== ws || !active.pending) return;

    const pairId = msg.pair_id;
    const phoneTokenHash = msg.phone_token_hash;
    const M2 = msg.M2;
    const wrapNonce = msg.wrap_nonce;
    const wrapCt = msg.wrap_ct;

    if (
      !isValidUuidV4(pairId) ||
      !isValidSha256Hex(phoneTokenHash) ||
      !isValidBase64Url(M2, { exactBytes: 32 }) ||
      !isValidBase64Url(wrapNonce, { exactBytes: 12 }) ||
      !isValidBase64Url(wrapCt, { minBytes: 16, maxBytes: 1024 })
    ) {
      await this.handleHostReject(ws);
      return;
    }

    const pending = active.pending;
    active.pending = null;
    clearTimeout(pending.timer);

    const pcStub = this.env.PC_RELAYS.get(this.env.PC_RELAYS.idFromName(active.pcHostId));
    const commitRes = await pcStub.fetch("https://internal/internal/pair/commit", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({
        pc_host_secret: active.pcHostSecret,
        pair_id: pairId,
        phone_token_hash: phoneTokenHash,
        session_code: active.sessionCode,
      }),
    });

    if (!commitRes.ok) {
      pending.resolve({ ok: false });
      await this.destroySession("commit_failed", true);
      return;
    }

    pending.resolve({
      ok: true,
      body: { M2, wrap_nonce: wrapNonce, wrap_ct: wrapCt },
    });

    this.safeSend(active.pcWs, { t: "committed", pair_id: pairId });
    this.session = null;
    await this.state.storage.deleteAlarm();
    try {
      active.pcWs.close(1000, "paired");
    } catch {
      // Ignore.
    }
  }

  private async handleHostReject(ws: WebSocket): Promise<void> {
    const active = this.session;
    if (!active || active.pcWs !== ws) return;

    const pending = active.pending;
    active.pending = null;
    if (pending) {
      clearTimeout(pending.timer);
      pending.resolve({ ok: false });
    }

    const exhausted = active.exchangeCount >= PAIRING_MAX_EXCHANGES;
    await this.recordPcPairFail(active.pcHostId, active.sessionCode, exhausted);
    if (exhausted) {
      await this.destroySession("too_many_attempts", true);
    }
  }

  private async recordPcPairFail(
    pcHostId: string,
    sessionCode: string,
    sessionClosed: boolean,
  ): Promise<void> {
    const pcStub = this.env.PC_RELAYS.get(this.env.PC_RELAYS.idFromName(pcHostId));
    await pcStub.fetch("https://internal/internal/pair/fail", {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ session_code: sessionCode, session_closed: sessionClosed }),
    });
  }

  private async destroySession(reason: string, notifyHost: boolean): Promise<void> {
    const active = this.session;
    this.session = null;
    await this.state.storage.deleteAlarm();
    if (!active) return;

    if (active.pending) {
      clearTimeout(active.pending.timer);
      active.pending.resolve({ ok: false });
      active.pending = null;
    }
    if (notifyHost) {
      this.safeSend(active.pcWs, { t: "cancelled", reason });
      try {
        active.pcWs.close(1000, reason);
      } catch {
        // Ignore.
      }
    }
  }

  private safeSend(ws: WebSocket, payload: Record<string, unknown>): void {
    try {
      ws.send(JSON.stringify(payload));
    } catch {
      // Ignore closed socket.
    }
  }
}
