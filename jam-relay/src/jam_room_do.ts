import {
  defaultCreateWebSocketPair,
  defaultWebSocketResponse,
  EMPTY_GRACE_MS,
  Env,
  GUEST_RATE_LIMIT,
  HOST_RATE_LIMIT,
  IDLE_TTL_MS,
  jsonResponse,
  MAX_MESSAGE_BYTES,
  MAX_ROOM_MEMBERS,
  MemberSummary,
  normalizeRoomCode,
  PING_RATE_LIMIT,
  PING_RATE_WINDOW_MS,
  RATE_WINDOW_MS,
  sanitizeMemberName,
  STALE_SOCKET_MS,
  STALE_SWEEP_MS,
  utf8ByteLength,
  VALID_CMD_KINDS,
} from "./types.js";

interface RateBucket {
  windowStart: number;
  count: number;
}

interface MemberConn {
  id: string;
  name: string;
  ws: WebSocket;
  lastSeenAt: number;
  msgBucket: RateBucket;
  pingBucket: RateBucket;
}

/**
 * Per-room Durable Object for Kotone Listen together ("Jam").
 *
 * Persistence policy:
 * - All room state (members, queue/playback state, tick, permissions) is kept strictly
 *   in isolate memory and is NEVER written to durable storage (`state.storage.put` is never called).
 * - Only Durable Object alarms (`setAlarm` / `deleteAlarm`) are used to sweep unresponsive
 *   sockets, expire empty rooms after a best-effort reconnect grace period, and cap idle rooms.
 * - Request URLs, room codes, display names, and message payloads are never logged.
 */
export class JamRoomDO {
  private readonly state: DurableObjectState;
  private readonly env: Env;

  private active = false;
  private hostId: string | null = null;
  private control = false;
  private queue = true;
  private latestState: Record<string, unknown> | null = null;
  private latestTick: Record<string, unknown> | null = null;
  private readonly members = new Map<WebSocket, MemberConn>();
  private emptySince: number | null = null;
  private lastActivityAt = 0;

  private pendingStateFlush = false;
  private pendingStateTimer: unknown = null;
  private nextSweepAt: number | null = null;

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

  private nextMemberId(): string {
    if (this.env.__hooks?.randomId) return this.env.__hooks.randomId();
    return crypto.randomUUID();
  }

  private scheduleTimer(fn: () => void, ms: number): unknown {
    if (this.env.__hooks?.schedule) return this.env.__hooks.schedule(fn, ms);
    return setTimeout(fn, ms);
  }

  private cancelTimer(handle: unknown): void {
    if (handle === null || handle === undefined) return;
    if (this.env.__hooks?.cancelSchedule) {
      this.env.__hooks.cancelSchedule(handle);
      return;
    }
    clearTimeout(handle as ReturnType<typeof setTimeout>);
  }

  async fetch(req: Request): Promise<Response> {
    if (req.headers.get("upgrade")?.toLowerCase() !== "websocket") {
      return jsonResponse({ error: "upgrade_required" }, 426);
    }

    const url = new URL(req.url);
    const codeParam = url.searchParams.get("code");
    const create = url.searchParams.get("create") === "1";
    const name = sanitizeMemberName(url.searchParams.get("name"));

    const [client, server] = this.createWebSocketPair();
    server.accept();

    if (!normalizeRoomCode(codeParam)) {
      this.safeSendJson(server, { t: "error", code: "not_found" });
      this.safeClose(server, 1000, "not_found");
      return this.webSocketResponse(client);
    }

    const now = this.now();

    // Expire any stale empty room or idle room synchronously before evaluating create/join.
    if (this.active) {
      if (this.members.size === 0 && this.emptySince !== null && now - this.emptySince >= EMPTY_GRACE_MS) {
        await this.resetRoom();
      } else if (now - this.lastActivityAt >= IDLE_TTL_MS) {
        await this.endRoom("idle_timeout");
      }
    }

    if (create) {
      if (this.active) {
        this.safeSendJson(server, { t: "error", code: "taken" });
        this.safeClose(server, 1000, "taken");
        return this.webSocketResponse(client);
      }
      this.active = true;
      this.control = false;
      this.queue = true;
      this.latestState = null;
      this.latestTick = null;
      this.emptySince = null;
      this.lastActivityAt = now;
    } else {
      if (!this.active) {
        this.safeSendJson(server, { t: "error", code: "not_found" });
        this.safeClose(server, 1000, "not_found");
        return this.webSocketResponse(client);
      }
      if (this.members.size >= MAX_ROOM_MEMBERS) {
        this.safeSendJson(server, { t: "error", code: "full" });
        this.safeClose(server, 1000, "full");
        return this.webSocketResponse(client);
      }
    }

    const member: MemberConn = {
      id: this.nextMemberId(),
      name,
      ws: server,
      lastSeenAt: now,
      msgBucket: { windowStart: now, count: 0 },
      pingBucket: { windowStart: now, count: 0 },
    };

    const wasEmpty = this.members.size === 0;
    this.members.set(server, member);
    this.emptySince = null;
    this.lastActivityAt = now;

    // Room creator, or the first member to enter an empty (hostless) room during grace, becomes host.
    if (create || wasEmpty || this.hostId === null) {
      this.hostId = member.id;
    }

    server.addEventListener("message", (event) => {
      void this.handleMessage(server, event.data);
    });
    server.addEventListener("close", () => {
      void this.removeMember(server);
    });
    server.addEventListener("error", () => {
      void this.removeMember(server);
    });

    const summaries = this.memberSummaries();
    this.safeSendJson(server, {
      t: "welcome",
      you: member.id,
      host: this.hostId,
      control: this.control,
      queue: this.queue,
      members: summaries,
      state: this.latestState,
      tick: this.latestTick,
      now,
    });

    this.broadcastOthers(server, {
      t: "members",
      host: this.hostId,
      members: summaries,
    });

    await this.scheduleNextAlarm();
    return this.webSocketResponse(client);
  }

  async alarm(): Promise<void> {
    if (!this.active) {
      await this.state.storage.deleteAlarm();
      return;
    }

    const now = this.now();

    if (this.pendingStateFlush) {
      this.tryFlushPendingState(now);
    }

    if (this.members.size === 0) {
      if (
        this.emptySince === null ||
        now - this.emptySince >= EMPTY_GRACE_MS ||
        now - this.lastActivityAt >= IDLE_TTL_MS
      ) {
        await this.resetRoom();
        return;
      }
      await this.scheduleNextAlarm();
      return;
    }

    if (now - this.lastActivityAt >= IDLE_TTL_MS) {
      await this.endRoom("idle_timeout");
      return;
    }

    // Evict unresponsive sockets (e.g. half-open drops where close never arrived).
    for (const [ws, member] of Array.from(this.members.entries())) {
      if (now - member.lastSeenAt >= STALE_SOCKET_MS) {
        this.safeClose(ws, 1001, "timeout");
        await this.removeMember(ws);
      }
    }

    // Clear the completed sweep slot so scheduleNextAlarm sets the next 30s sweep.
    this.nextSweepAt = null;
    if (this.active) {
      await this.scheduleNextAlarm();
    }
  }

  private async handleMessage(ws: WebSocket, data: unknown): Promise<void> {
    const member = this.members.get(ws);
    if (!member || !this.active) return;

    const now = this.now();
    member.lastSeenAt = now;

    // Enforce frame type and 512 KiB UTF-8 byte limit before JSON parsing.
    if (typeof data !== "string") {
      this.safeClose(ws, 1009, "message_too_large");
      await this.removeMember(ws);
      return;
    }
    const byteLen = utf8ByteLength(data);
    if (byteLen > MAX_MESSAGE_BYTES) {
      this.safeClose(ws, 1009, "message_too_large");
      await this.removeMember(ws);
      return;
    }

    // Keepalive plain-text ping does not refresh room idle activity.
    if (data === "ping") {
      if (this.consumeBucket(member.pingBucket, now, PING_RATE_WINDOW_MS, PING_RATE_LIMIT)) {
        this.safeSendText(ws, "pong");
      }
      return;
    }

    const isHost = member.id === this.hostId;
    const rateLimit = isHost ? HOST_RATE_LIMIT : GUEST_RATE_LIMIT;

    // For non-host sockets, large frames (>128 bytes cannot be `ping` or `bye`) consume the
    // message rate-limit bucket BEFORE JSON.parse so malformed/unknown/host-only floods cannot bypass it.
    let bucketConsumed = false;
    if (!isHost && byteLen > 128) {
      if (!this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, GUEST_RATE_LIMIT)) {
        this.safeSendJson(ws, { t: "error", code: "rate" });
        return;
      }
      bucketConsumed = true;
    }

    let parsed: Record<string, unknown>;
    try {
      const value: unknown = JSON.parse(data);
      if (!value || typeof value !== "object" || Array.isArray(value)) {
        if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, rateLimit)) {
          this.safeSendJson(ws, { t: "error", code: "rate" });
        }
        return;
      }
      parsed = value as Record<string, unknown>;
    } catch {
      if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, rateLimit)) {
        this.safeSendJson(ws, { t: "error", code: "rate" });
      }
      return;
    }

    const type = parsed.t;
    if (typeof type !== "string") {
      if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, rateLimit)) {
        this.safeSendJson(ws, { t: "error", code: "rate" });
      }
      return;
    }

    // Clock-sync ping uses the separate ping quota and does not extend idle TTL.
    if (type === "ping" && !bucketConsumed) {
      if (!this.consumeBucket(member.pingBucket, now, PING_RATE_WINDOW_MS, PING_RATE_LIMIT)) {
        return;
      }
      const clientTs = parsed.c;
      if (typeof clientTs === "number" && Number.isFinite(clientTs)) {
        this.safeSendJson(ws, { t: "pong", c: clientTs, s: now });
      }
      return;
    }

    // `bye` is always exempt from rate limits.
    if (type === "bye") {
      this.safeClose(ws, 1000, "bye");
      await this.removeMember(ws);
      return;
    }

    // Host `end` and `control` are exempt from rate limits so room closing and permission toggles
    // can never be blocked or drift. Non-host attempts are rate-limited like any other guest frame.
    if (type === "end") {
      if (!isHost) {
        if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, GUEST_RATE_LIMIT)) {
          this.safeSendJson(ws, { t: "error", code: "rate" });
          return;
        }
        this.safeSendJson(ws, { t: "error", code: "denied", msg: "Only the host can do that" });
        return;
      }
      await this.endRoom("ended");
      return;
    }

    if (type === "control") {
      if (!isHost) {
        if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, GUEST_RATE_LIMIT)) {
          this.safeSendJson(ws, { t: "error", code: "rate" });
          return;
        }
        this.safeSendJson(ws, { t: "error", code: "denied", msg: "Only the host can do that" });
        return;
      }
      this.control = Boolean(parsed.on);
      this.queue = Boolean(parsed.queue);
      this.lastActivityAt = now;
      this.broadcastOthers(ws, {
        t: "control",
        on: this.control,
        queue: this.queue,
      });
      return;
    }

    if (type === "state") {
      if (!isHost) {
        if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, GUEST_RATE_LIMIT)) {
          this.safeSendJson(ws, { t: "error", code: "rate" });
          return;
        }
        this.safeSendJson(ws, { t: "error", code: "denied", msg: "Only the host can do that" });
        return;
      }
      if (
        !Array.isArray(parsed.queue) ||
        typeof parsed.index !== "number" ||
        !Number.isFinite(parsed.index) ||
        typeof parsed.vid !== "string" ||
        typeof parsed.pos !== "number" ||
        !Number.isFinite(parsed.pos) ||
        typeof parsed.playing !== "boolean"
      ) {
        if (!this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, HOST_RATE_LIMIT)) {
          this.safeSendJson(ws, { t: "error", code: "rate" });
        }
        return;
      }

      const stamped: Record<string, unknown> = {
        ...parsed,
        t: "state",
        ts: now,
      };
      this.latestState = stamped;
      // Clear stale tick so late joiners' welcome never overwrites newer state with an older tick.
      this.latestTick = null;
      this.lastActivityAt = now;

      if (this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, HOST_RATE_LIMIT)) {
        this.clearPendingStateFlush();
        this.broadcastOthers(ws, stamped);
      } else {
        // Coalesce burst host state updates instead of dropping the final state.
        this.pendingStateFlush = true;
        if (this.pendingStateTimer === null) {
          const delayMs = Math.max(10, member.msgBucket.windowStart + RATE_WINDOW_MS - now);
          this.pendingStateTimer = this.scheduleTimer(() => {
            this.pendingStateTimer = null;
            this.tryFlushPendingState(this.now());
          }, delayMs);
        }
      }
      return;
    }

    // All remaining message types (tick, req, unknown `t`) consume the rate bucket first.
    if (!bucketConsumed && !this.consumeBucket(member.msgBucket, now, RATE_WINDOW_MS, rateLimit)) {
      this.safeSendJson(ws, { t: "error", code: "rate" });
      return;
    }

    if (type === "tick") {
      if (!isHost) {
        this.safeSendJson(ws, { t: "error", code: "denied", msg: "Only the host can do that" });
        return;
      }
      if (
        typeof parsed.vid !== "string" ||
        parsed.vid.length > 32 ||
        typeof parsed.pos !== "number" ||
        !Number.isFinite(parsed.pos) ||
        parsed.pos < 0 ||
        typeof parsed.playing !== "boolean"
      ) {
        return;
      }

      // If a host state was queued for coalesced flush, flush it before sending a newer tick.
      if (this.pendingStateFlush && this.latestState) {
        this.clearPendingStateFlush();
        this.broadcastOthers(ws, this.latestState);
      }

      const stamped = {
        t: "tick",
        vid: parsed.vid,
        pos: Math.floor(parsed.pos),
        playing: parsed.playing,
        ts: now,
      };
      this.latestTick = stamped;
      this.lastActivityAt = now;
      this.broadcastOthers(ws, stamped);
      return;
    }

    if (type === "req") {
      const cmd = parsed.cmd;
      if (!cmd || typeof cmd !== "object" || Array.isArray(cmd)) return;
      const kind = (cmd as Record<string, unknown>).k;
      if (typeof kind !== "string" || !VALID_CMD_KINDS.has(kind)) return;

      const isControlCmd = kind !== "add" && kind !== "next";
      if (!isHost) {
        if (isControlCmd && !this.control) {
          this.safeSendJson(ws, {
            t: "error",
            code: "denied",
            msg: "Only the host can control playback",
          });
          return;
        }
        if (!isControlCmd && !this.queue) {
          this.safeSendJson(ws, {
            t: "error",
            code: "denied",
            msg: "The host turned off adding songs",
          });
          return;
        }
      }

      this.lastActivityAt = now;
      const hostSocket = this.findHostSocket();
      if (hostSocket) {
        this.safeSendJson(hostSocket, {
          t: "req",
          from: member.id,
          name: member.name,
          cmd,
        });
      }
    }
  }

  private tryFlushPendingState(now: number): void {
    if (!this.active || !this.pendingStateFlush || !this.latestState) {
      this.clearPendingStateFlush();
      return;
    }
    const hostSocket = this.findHostSocket();
    if (!hostSocket) {
      this.clearPendingStateFlush();
      return;
    }
    const hostMember = this.members.get(hostSocket);
    if (!hostMember) {
      this.clearPendingStateFlush();
      return;
    }
    if (now - hostMember.msgBucket.windowStart >= RATE_WINDOW_MS) {
      hostMember.msgBucket.windowStart = now;
      hostMember.msgBucket.count = 1;
      this.clearPendingStateFlush();
      this.broadcastOthers(hostSocket, this.latestState);
    } else if (this.pendingStateTimer === null) {
      const delayMs = Math.max(10, hostMember.msgBucket.windowStart + RATE_WINDOW_MS - now);
      this.pendingStateTimer = this.scheduleTimer(() => {
        this.pendingStateTimer = null;
        this.tryFlushPendingState(this.now());
      }, delayMs);
    }
  }

  private clearPendingStateFlush(): void {
    this.pendingStateFlush = false;
    if (this.pendingStateTimer !== null) {
      this.cancelTimer(this.pendingStateTimer);
      this.pendingStateTimer = null;
    }
  }

  private async removeMember(ws: WebSocket): Promise<void> {
    const member = this.members.get(ws);
    if (!member) return;
    this.members.delete(ws);

    if (!this.active) return;

    const now = this.now();
    this.lastActivityAt = now;

    if (this.members.size === 0) {
      this.clearPendingStateFlush();
      this.hostId = null;
      this.emptySince = now;
      await this.scheduleNextAlarm();
      return;
    }

    if (member.id === this.hostId) {
      this.clearPendingStateFlush();
      const nextHost = this.members.values().next().value as MemberConn | undefined;
      this.hostId = nextHost ? nextHost.id : null;
    }

    const summaries = this.memberSummaries();
    this.broadcastAll({
      t: "members",
      host: this.hostId,
      members: summaries,
    });
    await this.scheduleNextAlarm();
  }

  private async endRoom(reason: string): Promise<void> {
    const sockets = Array.from(this.members.keys());
    this.clearPendingStateFlush();
    this.active = false;
    this.hostId = null;
    this.control = false;
    this.queue = true;
    this.latestState = null;
    this.latestTick = null;
    this.emptySince = null;
    this.lastActivityAt = 0;
    this.nextSweepAt = null;
    this.members.clear();

    for (const ws of sockets) {
      this.safeSendJson(ws, { t: "ended" });
      this.safeClose(ws, 1000, reason);
    }

    await this.state.storage.deleteAlarm();
  }

  private async resetRoom(): Promise<void> {
    this.clearPendingStateFlush();
    this.active = false;
    this.hostId = null;
    this.control = false;
    this.queue = true;
    this.latestState = null;
    this.latestTick = null;
    this.emptySince = null;
    this.lastActivityAt = 0;
    this.nextSweepAt = null;
    this.members.clear();
    await this.state.storage.deleteAlarm();
  }

  private async scheduleNextAlarm(): Promise<void> {
    if (!this.active) {
      this.nextSweepAt = null;
      await this.state.storage.deleteAlarm();
      return;
    }
    const now = this.now();
    const idleDeadline = this.lastActivityAt + IDLE_TTL_MS;
    if (this.members.size === 0) {
      this.nextSweepAt = null;
      const graceDeadline = (this.emptySince ?? now) + EMPTY_GRACE_MS;
      await this.state.storage.setAlarm(Math.min(graceDeadline, idleDeadline));
      return;
    }
    // Preserve an earlier scheduled sweep so frequent joins/leaves cannot starve stale-socket eviction.
    if (this.nextSweepAt === null || this.nextSweepAt <= now) {
      this.nextSweepAt = now + STALE_SWEEP_MS;
    }
    await this.state.storage.setAlarm(Math.min(this.nextSweepAt, idleDeadline));
  }

  private consumeBucket(
    bucket: RateBucket,
    now: number,
    windowMs: number,
    limit: number,
  ): boolean {
    if (now - bucket.windowStart >= windowMs) {
      bucket.windowStart = now;
      bucket.count = 1;
      return true;
    }
    if (bucket.count >= limit) {
      return false;
    }
    bucket.count += 1;
    return true;
  }

  private findHostSocket(): WebSocket | null {
    if (!this.hostId) return null;
    for (const [ws, member] of this.members.entries()) {
      if (member.id === this.hostId) return ws;
    }
    return null;
  }

  private memberSummaries(): MemberSummary[] {
    const out: MemberSummary[] = [];
    for (const member of this.members.values()) {
      out.push({ id: member.id, name: member.name });
    }
    return out;
  }

  private broadcastAll(payload: Record<string, unknown>): void {
    const text = JSON.stringify(payload);
    for (const ws of Array.from(this.members.keys())) {
      this.safeSendText(ws, text);
    }
  }

  private broadcastOthers(sender: WebSocket, payload: Record<string, unknown>): void {
    const text = JSON.stringify(payload);
    for (const ws of Array.from(this.members.keys())) {
      if (ws === sender) continue;
      this.safeSendText(ws, text);
    }
  }

  private safeSendJson(ws: WebSocket, payload: Record<string, unknown>): void {
    this.safeSendText(ws, JSON.stringify(payload));
  }

  private safeSendText(ws: WebSocket, text: string): void {
    try {
      ws.send(text);
    } catch {
      void this.removeMember(ws);
    }
  }

  private safeClose(ws: WebSocket, code: number, reason: string): void {
    try {
      ws.close(code, reason);
    } catch {
      // Ignore already-closed socket.
    }
  }
}
