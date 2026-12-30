import { beforeEach, describe, expect, it } from "vitest";
import worker, { JamRoomDO, resetIpRateLimitsForTests } from "../src/index.js";
import {
  EMPTY_GRACE_MS,
  Env,
  GUEST_RATE_LIMIT,
  HOST_RATE_LIMIT,
  IDLE_TTL_MS,
  IP_INVITE_LIMIT_PER_MIN,
  IP_WS_LIMIT_PER_MIN,
  MAX_MESSAGE_BYTES,
  MAX_ROOM_MEMBERS,
  RATE_WINDOW_MS,
  STALE_SOCKET_MS,
  STALE_SWEEP_MS,
} from "../src/types.js";

/** Minimal linked in-memory WebSocket pair matching Cloudflare Workers' WebSocket semantics. */
class FakeWebSocket {
  peer: FakeWebSocket | null = null;
  readyState = 1; // OPEN
  accepted = false;
  readonly received: string[] = [];
  readonly closeEvents: Array<{ code: number; reason: string }> = [];
  private readonly listeners = new Map<string, Set<(ev: unknown) => void>>();

  accept(): void {
    this.accepted = true;
  }

  addEventListener(type: string, fn: (ev: unknown) => void): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(fn);
  }

  send(data: unknown): void {
    if (this.readyState !== 1) throw new Error("socket closed");
    const target = this.peer;
    if (!target || target.readyState !== 1) return;
    if (typeof data === "string") {
      target.received.push(data);
    }
    for (const fn of target.listeners.get("message") ?? []) {
      fn({ data });
    }
  }

  close(code = 1000, reason = ""): void {
    if (this.readyState === 3) return;
    this.readyState = 3;
    const ev = { code, reason };
    this.closeEvents.push(ev);
    for (const fn of this.listeners.get("close") ?? []) {
      fn(ev);
    }
    const target = this.peer;
    if (target && target.readyState !== 3) {
      target.readyState = 3;
      target.closeEvents.push(ev);
      for (const fn of target.listeners.get("close") ?? []) {
        fn(ev);
      }
    }
  }

  /** Simulates a silent network drop where no close frame reaches the peer. */
  dropSilently(): void {
    this.readyState = 3;
  }

  jsonMessages(): Array<Record<string, unknown>> {
    return this.received
      .filter((m) => m.startsWith("{"))
      .map((m) => JSON.parse(m) as Record<string, unknown>);
  }
}

function createFakeWsPair(): [FakeWebSocket, FakeWebSocket] {
  const a = new FakeWebSocket();
  const b = new FakeWebSocket();
  a.peer = b;
  b.peer = a;
  return [a, b];
}

class FakeStorage {
  readonly data = new Map<string, unknown>();
  putCalls = 0;
  alarmTime: number | null = null;

  async get<T>(key: string): Promise<T | undefined> {
    const val = this.data.get(key);
    return val === undefined ? undefined : (structuredClone(val) as T);
  }

  async put(key: string, value: unknown): Promise<void> {
    this.putCalls += 1;
    this.data.set(key, structuredClone(value));
  }

  async delete(key: string): Promise<boolean> {
    return this.data.delete(key);
  }

  async setAlarm(time: number): Promise<void> {
    this.alarmTime = time;
  }

  async deleteAlarm(): Promise<void> {
    this.alarmTime = null;
  }
}

class FakeNamespace {
  readonly instances = new Map<string, { instance: JamRoomDO; storage: FakeStorage }>();

  constructor(private readonly factory: (state: DurableObjectState) => JamRoomDO) {}

  idFromName(name: string): DurableObjectId {
    return { toString: () => name, name } as unknown as DurableObjectId;
  }

  get(id: DurableObjectId): DurableObjectStub {
    const key = id.toString();
    let entry = this.instances.get(key);
    if (!entry) {
      const storage = new FakeStorage();
      const state = { storage } as unknown as DurableObjectState;
      entry = { instance: this.factory(state), storage };
      this.instances.set(key, entry);
    }
    return {
      fetch: (input: RequestInfo | URL, init?: RequestInit) => {
        const req = input instanceof Request ? input : new Request(input.toString(), init);
        return entry!.instance.fetch(req);
      },
    } as unknown as DurableObjectStub;
  }

  /** Simulates Durable Object eviction/restart while preserving storage/alarm state. */
  evict(name: string): void {
    const entry = this.instances.get(name);
    if (!entry) return;
    const state = { storage: entry.storage } as unknown as DurableObjectState;
    entry.instance = this.factory(state);
  }
}

interface ScheduledTimer {
  id: number;
  at: number;
  fn: () => void;
  cancelled: boolean;
}

class TestHarness {
  nowMs = 1_750_000_000_000;
  private idSeq = 0;
  private timerSeq = 0;
  readonly timers: ScheduledTimer[] = [];
  readonly wsMap = new WeakMap<Response, FakeWebSocket>();
  readonly rooms: FakeNamespace;
  readonly env: Env;

  constructor() {
    this.env = {
      JAM_ROOMS: null as unknown as DurableObjectNamespace,
      __hooks: {
        now: () => this.nowMs,
        createWebSocketPair: () => {
          const [client, server] = createFakeWsPair();
          return [client as unknown as WebSocket, server as unknown as WebSocket];
        },
        webSocketResponse: (client) => {
          const res = new Response(null, { status: 200 });
          this.wsMap.set(res, client as unknown as FakeWebSocket);
          return res;
        },
        schedule: (fn, ms) => {
          const timer: ScheduledTimer = {
            id: ++this.timerSeq,
            at: this.nowMs + ms,
            fn,
            cancelled: false,
          };
          this.timers.push(timer);
          return timer.id;
        },
        cancelSchedule: (handle) => {
          const found = this.timers.find((t) => t.id === handle);
          if (found) found.cancelled = true;
        },
        randomBytes: (len) => {
          const out = new Uint8Array(len);
          for (let i = 0; i < len; i++) out[i] = (i + 1) * 7;
          return out;
        },
        randomId: () => `m${++this.idSeq}`,
      },
    };
    this.rooms = new FakeNamespace((state) => new JamRoomDO(state, this.env));
    this.env.JAM_ROOMS = this.rooms as unknown as DurableObjectNamespace;
  }

  advance(ms: number): void {
    this.nowMs += ms;
    for (const timer of this.timers) {
      if (!timer.cancelled && timer.at <= this.nowMs) {
        timer.cancelled = true;
        timer.fn();
      }
    }
  }

  async connectWs(
    code: string,
    opts: { create?: boolean; name?: string; ip?: string } = {},
  ): Promise<{ res: Response; ws?: FakeWebSocket }> {
    const params = new URLSearchParams({
      create: opts.create ? "1" : "0",
      name: opts.name ?? "Listener",
      v: "1",
    });
    const req = new Request(`https://kotone-jam.hisameria.com/jam/${code}?${params.toString()}`, {
      method: "GET",
      headers: {
        upgrade: "websocket",
        "cf-connecting-ip": opts.ip ?? "203.0.113.10",
      },
    });
    const res = await worker.fetch(req, this.env);
    return { res, ws: this.wsMap.get(res) };
  }

  async fetchInvite(
    pathAndQuery: string,
    headers: Record<string, string> = {},
  ): Promise<Response> {
    const req = new Request(`https://kotone-jam.hisameria.com${pathAndQuery}`, {
      method: "GET",
      headers: {
        "cf-connecting-ip": "203.0.113.20",
        ...headers,
      },
    });
    return worker.fetch(req, this.env);
  }

  async triggerAlarm(code: string): Promise<void> {
    const entry = this.rooms.instances.get(code);
    if (!entry) return;
    await entry.instance.alarm();
  }

  assertZeroPersistentWrites(): void {
    for (const [, entry] of this.rooms.instances) {
      expect(entry.storage.putCalls).toBe(0);
      expect(entry.storage.data.size).toBe(0);
    }
  }
}

function sampleState(vid = "dQw4w9WgXcQ", pos = 1200, extra: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    t: "state",
    queue: [
      {
        id: vid,
        title: "Sample Track",
        artists: [{ name: "Artist", id: "UC1234567890" }],
        album: { name: "Album", id: "MPREb123" },
        duration: 210,
        thumbs: [{ url: "https://i.ytimg.com/vi/dQw4w9WgXcQ/hqdefault.jpg", width: 480, height: 360 }],
        track_nr: 1,
        plays: 1000,
      },
    ],
    index: 0,
    by: {},
    owner: {},
    vid,
    pos,
    playing: true,
    guest_waiting: 5,
    ...extra,
  };
}

describe("Kotone Jam Relay", () => {
  let h: TestHarness;

  beforeEach(() => {
    resetIpRateLimitsForTests();
    h = new TestHarness();
  });

  it("handles health, OPTIONS, and unknown paths", async () => {
    const health = await worker.fetch(
      new Request("https://kotone-jam.hisameria.com/v1/health"),
      h.env,
    );
    expect(health.status).toBe(200);
    expect(await health.json()).toEqual({ ok: true });

    const opt = await worker.fetch(
      new Request("https://kotone-jam.hisameria.com/jam/ABC234", { method: "OPTIONS" }),
      h.env,
    );
    expect(opt.status).toBe(405);

    const missing = await worker.fetch(
      new Request("https://kotone-jam.hisameria.com/nope"),
      h.env,
    );
    expect(missing.status).toBe(404);
  });

  it("creates, joins, rejects duplicate/missing/invalid codes, and caps at 16 members", async () => {
    // Invalid room code returns structured WS error instead of HTTP failure (prevents client retry loop).
    const invalid = await h.connectWs("BAD0I1", { create: false });
    expect(invalid.ws?.jsonMessages()).toEqual([{ t: "error", code: "not_found" }]);
    expect(invalid.ws?.readyState).toBe(3);

    // Joining a nonexistent room returns not_found.
    const missing = await h.connectWs("ABC234", { create: false, name: "Alice" });
    expect(missing.ws?.jsonMessages()).toEqual([{ t: "error", code: "not_found" }]);

    // Host creates the room.
    const hostConn = await h.connectWs("ABC234", { create: true, name: "Host" });
    const hostWs = hostConn.ws!;
    const welcome = hostWs.jsonMessages()[0]!;
    expect(welcome).toEqual({
      t: "welcome",
      you: "m1",
      host: "m1",
      control: false,
      queue: true,
      members: [{ id: "m1", name: "Host" }],
      state: null,
      tick: null,
      now: h.nowMs,
    });

    // Duplicate create is refused with `taken`.
    const dup = await h.connectWs("ABC234", { create: true, name: "Other" });
    expect(dup.ws?.jsonMessages()).toEqual([{ t: "error", code: "taken" }]);
    expect(dup.ws?.readyState).toBe(3);

    // Fill up to MAX_ROOM_MEMBERS (16 total: 1 host + 15 guests).
    for (let i = 2; i <= MAX_ROOM_MEMBERS; i++) {
      const guest = await h.connectWs("ABC234", {
        create: false,
        name: `Guest${i}`,
        ip: `203.0.113.${50 + i}`,
      });
      expect(guest.ws?.jsonMessages()[0]?.t).toBe("welcome");
    }

    // 17th member is refused with `full`.
    const overflow = await h.connectWs("ABC234", {
      create: false,
      name: "Overflow",
      ip: "203.0.113.200",
    });
    expect(overflow.ws?.jsonMessages()).toEqual([{ t: "error", code: "full" }]);
    expect(overflow.ws?.readyState).toBe(3);

    h.assertZeroPersistentWrites();
  });

  it("relays state and ticks, clears stale tick on new state, and enforces host/guest permissions", async () => {
    const host = (await h.connectWs("DEF456", { create: true, name: "Host" })).ws!;
    const guest1 = (await h.connectWs("DEF456", { create: false, name: "Alice" })).ws!;

    // Host sends state then tick.
    host.send(JSON.stringify(sampleState("dQw4w9WgXcQ", 1000)));
    h.advance(5_000);
    host.send(JSON.stringify({ t: "tick", vid: "dQw4w9WgXcQ", pos: 6000, playing: true }));

    // Host sends a newer state; older tick must be cleared before late joiner arrives.
    h.advance(2_000);
    host.send(JSON.stringify(sampleState("jNQXAC9IVRw", 0)));

    const guest2 = (await h.connectWs("DEF456", { create: false, name: "Bob" })).ws!;
    const bobWelcome = guest2.jsonMessages()[0]!;
    expect(bobWelcome.t).toBe("welcome");
    expect((bobWelcome.state as Record<string, unknown>).vid).toBe("jNQXAC9IVRw");
    expect((bobWelcome.state as Record<string, unknown>).ts).toBe(h.nowMs);
    expect(bobWelcome.tick).toBeNull();

    // Non-host cannot send host-only messages.
    guest1.send(JSON.stringify({ t: "end" }));
    guest1.send(JSON.stringify({ t: "control", on: true, queue: true }));
    guest1.send(JSON.stringify({ t: "tick", vid: "dQw4w9WgXcQ", pos: 0, playing: false }));
    const deniedMsgs = guest1.jsonMessages().filter((m) => m.t === "error");
    expect(deniedMsgs).toHaveLength(3);
    for (const m of deniedMsgs) {
      expect(m).toEqual({ t: "error", code: "denied", msg: "Only the host can do that" });
    }

    // Default permissions: queue=true, control=false.
    guest1.send(JSON.stringify({ t: "req", cmd: { k: "skip" } }));
    expect(guest1.jsonMessages().at(-1)).toEqual({
      t: "error",
      code: "denied",
      msg: "Only the host can control playback",
    });

    guest1.send(
      JSON.stringify({ t: "req", cmd: { k: "add", track: { id: "dQw4w9WgXcQ", title: "Song" } } }),
    );
    expect(host.jsonMessages().at(-1)).toEqual({
      t: "req",
      from: "m2",
      name: "Alice",
      cmd: { k: "add", track: { id: "dQw4w9WgXcQ", title: "Song" } },
    });

    // Host flips permissions: control=true, queue=false.
    host.send(JSON.stringify({ t: "control", on: true, queue: false }));
    expect(guest1.jsonMessages().at(-1)).toEqual({ t: "control", on: true, queue: false });

    guest1.send(JSON.stringify({ t: "req", cmd: { k: "skip" } }));
    expect(host.jsonMessages().at(-1)).toEqual({
      t: "req",
      from: "m2",
      name: "Alice",
      cmd: { k: "skip" },
    });

    guest1.send(
      JSON.stringify({ t: "req", cmd: { k: "add", track: { id: "dQw4w9WgXcQ", title: "Song" } } }),
    );
    expect(guest1.jsonMessages().at(-1)).toEqual({
      t: "error",
      code: "denied",
      msg: "The host turned off adding songs",
    });

    h.assertZeroPersistentWrites();
  });

  it("allows worst-case 120-track UTF-8 RoomState and closes >512 KiB frames with 1009", async () => {
    const host = (await h.connectWs("GHK789", { create: true, name: "Host" })).ws!;
    const guest = (await h.connectWs("GHK789", { create: false, name: "Guest" })).ws!;

    const longJpTitle = "日本語の非常に長い楽曲タイトルとサブタイトルのテスト文字列".repeat(4);
    const queue = Array.from({ length: 120 }, (_, i) => ({
      id: `vid_${String(i).padStart(7, "0")}`,
      title: `${longJpTitle} #${i}`,
      artists: [
        { name: "アーティスト壱", id: "UCaaaaaaaaaaaaaaaaaaaaaa" },
        { name: "アーティスト弐", id: "UCbbbbbbbbbbbbbbbbbbbbbb" },
        { name: "アーティスト参", id: "UCcccccccccccccccccccccc" },
      ],
      album: { name: "とても長いアルバム名のテストコレクション", id: "MPREb_1234567890abcdef" },
      duration: 245,
      thumbs: [
        { url: "https://lh3.googleusercontent.com/sample-thumb-url-60=w60-h60-l90-rj", width: 60, height: 60 },
        { url: "https://lh3.googleusercontent.com/sample-thumb-url-120=w120-h120-l90-rj", width: 120, height: 120 },
        { url: "https://lh3.googleusercontent.com/sample-thumb-url-226=w226-h226-l90-rj", width: 226, height: 226 },
        { url: "https://lh3.googleusercontent.com/sample-thumb-url-544=w544-h544-l90-rj", width: 544, height: 544 },
      ],
      track_nr: i + 1,
      plays: 12345678,
    }));
    const entries = queue.map((_, i) => ({
      id: `00000000-0000-4000-8000-${String(i).padStart(12, "0")}`,
      owner: "m2",
      by: "ゲスト表示名",
    }));
    const by: Record<string, string> = {};
    const owner: Record<string, string> = {};
    for (const track of queue) {
      by[track.id] = "ゲスト表示名";
      owner[track.id] = "m2";
    }
    const heavyPayload = JSON.stringify({
      t: "state",
      queue,
      index: 20,
      by,
      owner,
      entries,
      vid: queue[20]!.id,
      pos: 42000,
      playing: true,
      play_now: true,
      guest_waiting: 20,
    });
    const heavyBytes = new TextEncoder().encode(heavyPayload).byteLength;
    expect(heavyBytes).toBeGreaterThan(150_000);
    expect(heavyBytes).toBeLessThan(MAX_MESSAGE_BYTES);

    host.send(heavyPayload);
    const receivedState = guest.jsonMessages().find((m) => m.t === "state");
    expect(receivedState).toBeDefined();
    expect((receivedState!.queue as unknown[]).length).toBe(120);

    // Frame exceeding 512 KiB closes the sender with 1009 without crashing the room.
    const oversized = "x".repeat(MAX_MESSAGE_BYTES + 10);
    guest.send(oversized);
    expect(guest.readyState).toBe(3);
    expect(guest.closeEvents[0]?.code).toBe(1009);
    expect(host.readyState).toBe(1);

    h.assertZeroPersistentWrites();
  });

  it("enforces guest/IP rate limits, coalesces burst host state, and never blocks control/end/bye", async () => {
    const host = (await h.connectWs("JKM234", { create: true, name: "Host", ip: "198.51.100.1" })).ws!;
    const guest = (await h.connectWs("JKM234", { create: false, name: "Guest", ip: "198.51.100.2" })).ws!;

    // Clock-sync & keepalive pings use their own bucket and never trip req limits.
    for (let i = 0; i < 5; i++) {
      guest.send(JSON.stringify({ t: "ping", c: 1000 + i }));
    }
    guest.send("ping");
    expect(guest.received.includes("pong")).toBe(true);
    expect(guest.jsonMessages().filter((m) => m.t === "pong")).toHaveLength(5);

    // Guest sends GUEST_RATE_LIMIT (20) allowed requests; 21st returns `rate` while keeping socket open.
    for (let i = 0; i < GUEST_RATE_LIMIT; i++) {
      guest.send(JSON.stringify({ t: "req", cmd: { k: "add", track: { id: "dQw4w9WgXcQ", title: `S${i}` } } }));
    }
    guest.send(JSON.stringify({ t: "req", cmd: { k: "add", track: { id: "dQw4w9WgXcQ", title: "Extra" } } }));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "error", code: "rate" });
    expect(guest.readyState).toBe(1);

    // Host sends burst states past HOST_RATE_LIMIT (60): final state must still arrive after window reset.
    const totalBurst = HOST_RATE_LIMIT + 10;
    for (let i = 1; i <= totalBurst; i++) {
      host.send(JSON.stringify(sampleState("dQw4w9WgXcQ", i * 100)));
    }
    const statesBeforeFlush = guest.jsonMessages().filter((m) => m.t === "state");
    expect(statesBeforeFlush).toHaveLength(HOST_RATE_LIMIT);
    expect(statesBeforeFlush.at(-1)?.pos).toBe(HOST_RATE_LIMIT * 100);

    // Even while host's rate bucket is saturated, `control` is never dropped.
    host.send(JSON.stringify({ t: "control", on: true, queue: true }));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "control", on: true, queue: true });

    // Advancing past the 10s window flushes the coalesced latest state (#70) to the guest.
    h.advance(RATE_WINDOW_MS + 50);
    const statesAfterFlush = guest.jsonMessages().filter((m) => m.t === "state");
    expect(statesAfterFlush.at(-1)?.pos).toBe(totalBurst * 100);

    // Exhaust host rate limit again, then immediately send `end` — `end` must still work!
    for (let i = 1; i <= HOST_RATE_LIMIT + 5; i++) {
      host.send(JSON.stringify(sampleState("dQw4w9WgXcQ", i)));
    }
    host.send(JSON.stringify({ t: "end" }));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "ended" });
    expect(guest.readyState).toBe(3);
    expect(host.readyState).toBe(3);

    // Room is immediately wiped after `end`.
    const afterEnd = await h.connectWs("JKM234", { create: false, ip: "198.51.100.3" });
    expect(afterEnd.ws?.jsonMessages()).toEqual([{ t: "error", code: "not_found" }]);

    // IP WS connect rate limit: 30/min passes, 31st returns 429.
    const floodIp = "198.51.100.99";
    for (let i = 0; i < IP_WS_LIMIT_PER_MIN; i++) {
      const r = await h.connectWs("MNP567", { create: false, ip: floodIp });
      expect(r.res.status).toBe(200);
    }
    const blockedWs = await h.connectWs("MNP567", { create: false, ip: floodIp });
    expect(blockedWs.res.status).toBe(429);

    // IP invite page rate limit: 60/min passes, 61st returns 429.
    for (let i = 0; i < IP_INVITE_LIMIT_PER_MIN; i++) {
      const r = await h.fetchInvite("/jam/?c=ABC234", { "cf-connecting-ip": "198.51.100.88" });
      expect(r.status).toBe(200);
    }
    const blockedInvite = await h.fetchInvite("/jam/?c=ABC234", { "cf-connecting-ip": "198.51.100.88" });
    expect(blockedInvite.status).toBe(429);

    h.assertZeroPersistentWrites();
  });

  it("evicts unresponsive sockets after 90s via alarm and promotes the next host", async () => {
    const host = (await h.connectWs("PQR345", { create: true, name: "Host" })).ws!;
    const guest = (await h.connectWs("PQR345", { create: false, name: "Guest" })).ws!;

    // Host drops silently without sending a close frame.
    host.dropSilently();

    // Guest keeps sending pings every 25s while alarms sweep every 30s.
    h.advance(STALE_SWEEP_MS);
    guest.send("ping");
    await h.triggerAlarm("PQR345");
    expect(guest.jsonMessages().filter((m) => m.t === "members")).toHaveLength(0);

    h.advance(STALE_SWEEP_MS);
    guest.send("ping");
    await h.triggerAlarm("PQR345");
    expect(guest.jsonMessages().filter((m) => m.t === "members")).toHaveLength(0);

    // At 90s total silence, host is evicted and guest is promoted to host.
    h.advance(STALE_SOCKET_MS - 2 * STALE_SWEEP_MS);
    await h.triggerAlarm("PQR345");

    const membersUpdate = guest.jsonMessages().filter((m) => m.t === "members").at(-1);
    expect(membersUpdate).toEqual({
      t: "members",
      host: "m2",
      members: [{ id: "m2", name: "Guest" }],
    });

    // Promoted guest can now send host state.
    guest.send(JSON.stringify(sampleState("dQw4w9WgXcQ", 500)));
    expect(guest.jsonMessages().filter((m) => m.t === "error")).toHaveLength(0);

    h.assertZeroPersistentWrites();
  });

  it("handles solo-host empty grace rejoin, grace expiry, DO eviction, and 6h idle timeout (excluding pings)", async () => {
    const host = (await h.connectWs("STU678", { create: true, name: "Solo" })).ws!;
    host.send(JSON.stringify(sampleState("dQw4w9WgXcQ", 3333)));

    // Solo host disconnects; room enters 3-min empty grace.
    host.close(1006, "dropped");
    h.advance(60_000);

    // Rejoining during grace with create=0 into empty (hostless) room promotes the joiner to host.
    const rejoined = (await h.connectWs("STU678", { create: false, name: "Solo" })).ws!;
    const rejoinWelcome = rejoined.jsonMessages()[0]!;
    expect(rejoinWelcome.you).toBe("m2");
    expect(rejoinWelcome.host).toBe("m2");
    expect((rejoinWelcome.state as Record<string, unknown>).pos).toBe(3333);

    // Disconnect again and let 3-minute grace expire.
    rejoined.send(JSON.stringify({ t: "bye" }));
    h.advance(EMPTY_GRACE_MS);
    await h.triggerAlarm("STU678");

    const afterGrace = await h.connectWs("STU678", { create: false, name: "Late" });
    expect(afterGrace.ws?.jsonMessages()).toEqual([{ t: "error", code: "not_found" }]);

    // Room code can be created fresh now; test DO eviction mid-grace.
    const host2 = (await h.connectWs("STU678", { create: true, name: "Fresh" })).ws!;
    host2.close(1006, "dropped");
    h.rooms.evict("STU678");
    await h.triggerAlarm("STU678");
    expect(h.rooms.instances.get("STU678")?.storage.alarmTime).toBeNull();
    const afterEvict = await h.connectWs("STU678", { create: false, name: "AfterEvict" });
    expect(afterEvict.ws?.jsonMessages()).toEqual([{ t: "error", code: "not_found" }]);

    // 6-hour idle timeout: keepalive pings do NOT extend idle TTL.
    const idleHost = (await h.connectWs("VWX892", { create: true, name: "Idle" })).ws!;
    const step = 30 * 60_000; // 30 minutes
    for (let elapsed = step; elapsed < IDLE_TTL_MS; elapsed += step) {
      h.advance(step);
      idleHost.send("ping");
      idleHost.send(JSON.stringify({ t: "ping", c: h.nowMs }));
      expect(idleHost.readyState).toBe(1);
    }
    h.advance(step);
    await h.triggerAlarm("VWX892");
    expect(idleHost.jsonMessages().at(-1)).toEqual({ t: "ended" });
    expect(idleHost.readyState).toBe(3);

    h.assertZeroPersistentWrites();
  });

  it("renders bilingual, device-aware, CSP-protected invite pages and rejects invalid codes safely", async () => {
    // Desktop Windows (English default)
    const winEn = await h.fetchInvite("/jam/?c=jmab-c234", {
      "accept-language": "en-US,en;q=0.9",
      "user-agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
    });
    expect(winEn.status).toBe(200);
    const csp = winEn.headers.get("content-security-policy") ?? "";
    expect(csp).toContain("default-src 'none'");
    expect(csp).toContain("script-src 'nonce-");
    expect(csp).toContain("frame-ancestors 'none'");
    expect(winEn.headers.get("x-content-type-options")).toBe("nosniff");
    expect(winEn.headers.get("x-frame-options")).toBe("DENY");
    const winEnHtml = await winEn.text();
    expect(winEnHtml).toContain("kotone://jam/ABC234");
    expect(winEnHtml).toContain("ABC 234");
    expect(winEnHtml).toContain("const autoLaunch = true;");
    expect(winEnHtml).toContain("Open in Kotone");
    expect(winEnHtml).toContain("https://kotone.hisameria.com/#download");
    expect(winEnHtml.toLowerCase()).not.toContain("ytm-rs");
    expect(winEnHtml.toLowerCase()).not.toContain("grapedjuice");

    // Desktop Linux (Japanese) via path route /jam/<CODE>
    const linuxJa = await h.fetchInvite("/jam/xyz789", {
      "accept-language": "ja,en-US;q=0.8",
      "user-agent": "Mozilla/5.0 (X11; Linux x86_64)",
    });
    expect(linuxJa.status).toBe(200);
    const linuxJaHtml = await linuxJa.text();
    expect(linuxJaHtml).toContain('<html lang="ja">');
    expect(linuxJaHtml).toContain("Kotone で開く");
    expect(linuxJaHtml).toContain("kotone://jam/XYZ789");

    // Mobile iOS: must NOT auto-launch or show Open in Kotone button (iOS app shares kotone:// scheme).
    const iosJa = await h.fetchInvite("/jam/?c=ABC234", {
      "accept-language": "ja-JP",
      "user-agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)",
    });
    expect(iosJa.status).toBe(200);
    const iosHtml = await iosJa.text();
    expect(iosHtml).toContain("const autoLaunch = false;");
    expect(iosHtml).not.toContain('href="kotone://jam/');
    expect(iosHtml).toContain("PC 版（Windows / Linux）専用機能です");
    expect(iosHtml).toContain("ABC 234");

    // Mobile Android (English)
    const androidEn = await h.fetchInvite("/jam/?c=ABC234", {
      "accept-language": "en-US",
      "user-agent": "Mozilla/5.0 (Linux; Android 15; Pixel 9) Mobile",
    });
    expect(androidEn.status).toBe(200);
    const androidHtml = await androidEn.text();
    expect(androidHtml).toContain("const autoLaunch = false;");
    expect(androidHtml).not.toContain('href="kotone://jam/');
    expect(androidHtml).toContain("Available on Kotone for PC (Windows / Linux)");

    // macOS: must NOT auto-launch; gives manual code entry guidance.
    const macEn = await h.fetchInvite("/jam/?c=ABC234", {
      "accept-language": "en-US",
      "user-agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_0) AppleWebKit/605.1.15",
    });
    expect(macEn.status).toBe(200);
    const macHtml = await macEn.text();
    expect(macHtml).toContain("const autoLaunch = false;");
    expect(macHtml).not.toContain('href="kotone://jam/');
    expect(macHtml).toContain("Enter the code manually in Kotone");

    // Invalid / XSS payload returns 400 safely with zero reflection and no kotone:// scheme.
    const xss = await h.fetchInvite("/jam/?c=%3Cscript%3Ealert(1)%3C/script%3E", {
      "accept-language": "en-US",
      "user-agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64)",
    });
    expect(xss.status).toBe(400);
    const xssHtml = await xss.text();
    expect(xssHtml).toContain("Invalid invitation link");
    expect(xssHtml).not.toContain("alert(1)");
    expect(xssHtml).not.toContain("kotone://");
  });

  it("rate-limits guest malformed JSON, unknown types, and host-only command floods", async () => {
    const _host = (await h.connectWs("XYZ234", { create: true, name: "Host", ip: "198.51.100.11" })).ws!;
    const guest = (await h.connectWs("XYZ234", { create: false, name: "Flooder", ip: "198.51.100.12" })).ws!;

    // Mix malformed JSON, unknown `t`, guest `control`/`end`/`state`/`tick`, and large invalid payloads.
    for (let i = 0; i < 4; i++) guest.send("{not-json");
    for (let i = 0; i < 4; i++) guest.send(JSON.stringify({ t: "unknown_kind", n: i }));
    for (let i = 0; i < 3; i++) guest.send(JSON.stringify({ t: "control", on: true, queue: true }));
    for (let i = 0; i < 3; i++) guest.send(JSON.stringify({ t: "end" }));
    for (let i = 0; i < 3; i++) guest.send(JSON.stringify({ t: "state", queue: [], index: 0, vid: "", pos: 0, playing: false }));
    for (let i = 0; i < 3; i++) guest.send(JSON.stringify({ t: "tick", vid: "dQw4w9WgXcQ", pos: 0, playing: false }));
    // Total so far: 20 frames (full GUEST_RATE_LIMIT). Next frames must all return `rate`, never bypass!
    guest.send("{" + "x".repeat(4000));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "error", code: "rate" });
    guest.send(JSON.stringify({ t: "control", on: true, queue: true }));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "error", code: "rate" });
    guest.send(JSON.stringify({ t: "end" }));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "error", code: "rate" });
    guest.send(JSON.stringify({ t: "unknown_kind" }));
    expect(guest.jsonMessages().at(-1)).toEqual({ t: "error", code: "rate" });

    // `bye` remains exempt even while the guest's bucket is exhausted.
    guest.send(JSON.stringify({ t: "bye" }));
    expect(guest.readyState).toBe(3);
    expect(_host.readyState).toBe(1);

    h.assertZeroPersistentWrites();
  });

  it("preserves the scheduled stale-socket sweep alarm across frequent joins and leaves", async () => {
    const host = (await h.connectWs("QRS567", { create: true, name: "Host" })).ws!;
    const steadyGuest = (await h.connectWs("QRS567", { create: false, name: "Steady" })).ws!;
    const storage = h.rooms.instances.get("QRS567")!.storage;
    const firstSweepAt = storage.alarmTime!;
    expect(firstSweepAt).toBe(h.nowMs + STALE_SWEEP_MS);

    // Host goes silently unresponsive.
    host.dropSilently();

    // Another guest joins and leaves 15s later: alarm must NOT be pushed past firstSweepAt!
    h.advance(15_000);
    steadyGuest.send("ping");
    const churn1 = (await h.connectWs("QRS567", { create: false, name: "Churn1", ip: "203.0.113.71" })).ws!;
    expect(storage.alarmTime).toBe(firstSweepAt);
    churn1.close(1000, "bye");
    expect(storage.alarmTime).toBe(firstSweepAt);

    // Fire 30s sweep cycles while churn continues every 15s; host must still be evicted at 90s.
    h.advance(15_000);
    await h.triggerAlarm("QRS567");
    expect(storage.alarmTime).toBe(h.nowMs + STALE_SWEEP_MS);

    h.advance(15_000);
    steadyGuest.send("ping");
    const churn2 = (await h.connectWs("QRS567", { create: false, name: "Churn2", ip: "203.0.113.72" })).ws!;
    churn2.close(1000, "bye");

    h.advance(15_000);
    await h.triggerAlarm("QRS567");

    h.advance(15_000);
    steadyGuest.send("ping");
    const churn3 = (await h.connectWs("QRS567", { create: false, name: "Churn3", ip: "203.0.113.73" })).ws!;
    churn3.close(1000, "bye");

    h.advance(15_000);
    await h.triggerAlarm("QRS567");

    const promoted = steadyGuest.jsonMessages().filter((m) => m.t === "members").at(-1);
    expect(promoted).toEqual({
      t: "members",
      host: "m2",
      members: [{ id: "m2", name: "Steady" }],
    });

    h.assertZeroPersistentWrites();
  });
});
