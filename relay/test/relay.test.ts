import { beforeEach, describe, expect, it } from "vitest";
import { sha256Hex } from "../src/crypto.js";
import worker, {
  PairingSessionDO,
  PcRelayDO,
  resetIpRateLimitsForTests,
} from "../src/index.js";
import {
  Env,
  PAIRING_MIN_FAIL_DELAY_MS,
  PAIRING_TTL_MS,
  PRESENCE_TTL_MS,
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

  send(data: string): void {
    if (this.readyState !== 1) throw new Error("socket closed");
    const target = this.peer;
    if (!target || target.readyState !== 1) return;
    target.received.push(data);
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
  alarmTime: number | null = null;

  async get<T>(key: string): Promise<T | undefined> {
    const val = this.data.get(key);
    return val === undefined ? undefined : (structuredClone(val) as T);
  }

  async put(key: string, value: unknown): Promise<void> {
    this.data.set(key, structuredClone(value));
  }

  async delete(key: string): Promise<boolean> {
    return this.data.delete(key);
  }

  async transaction<T>(fn: (txn: FakeStorage) => Promise<T>): Promise<T> {
    return fn(this);
  }

  async setAlarm(time: number): Promise<void> {
    this.alarmTime = time;
  }

  async deleteAlarm(): Promise<void> {
    this.alarmTime = null;
  }
}

class FakeNamespace<T extends { fetch(req: Request): Promise<Response>; alarm?(): Promise<void> }> {
  readonly instances = new Map<string, { instance: T; storage: FakeStorage }>();

  constructor(private readonly factory: (state: DurableObjectState) => T) {}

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
    const target = entry.instance;
    return {
      fetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
        const req = input instanceof Request ? input : new Request(input, init);
        return target.fetch(req);
      },
    } as unknown as DurableObjectStub;
  }

  async runDueAlarms(now: number): Promise<void> {
    for (const entry of this.instances.values()) {
      if (entry.storage.alarmTime !== null && now >= entry.storage.alarmTime) {
        entry.storage.alarmTime = null;
        await entry.instance.alarm?.();
      }
    }
  }
}

function b64u(bytes: number, fillByte = 0x42): string {
  const buf = Buffer.alloc(bytes, fillByte);
  return buf.toString("base64url");
}

function createHarness() {
  let currentTime = 1_766_700_000_000;
  const sleeps: number[] = [];

  const env: Env = {
    PAIRING_SESSIONS: null as unknown as DurableObjectNamespace,
    PC_RELAYS: null as unknown as DurableObjectNamespace,
    __hooks: {
      now: () => currentTime,
      sleep: async (ms: number) => {
        sleeps.push(ms);
      },
      createWebSocketPair: () => createFakeWsPair() as unknown as [WebSocket, WebSocket],
      webSocketResponse: (client: WebSocket) =>
        ({ status: 101, ok: false, webSocket: client }) as unknown as Response,
    },
  };

  const pairingNs = new FakeNamespace((state) => new PairingSessionDO(state, env));
  const pcNs = new FakeNamespace((state) => new PcRelayDO(state, env));
  env.PAIRING_SESSIONS = pairingNs as unknown as DurableObjectNamespace;
  env.PC_RELAYS = pcNs as unknown as DurableObjectNamespace;

  const advance = async (ms: number) => {
    currentTime += ms;
    await pairingNs.runDueAlarms(currentTime);
    await pcNs.runDueAlarms(currentTime);
  };

  const call = (
    path: string,
    init: RequestInit & { ip?: string; upgradeWs?: boolean } = {},
  ): Promise<Response> => {
    const headers = new Headers(init.headers);
    if (init.ip) headers.set("cf-connecting-ip", init.ip);
    if (init.upgradeWs) headers.set("upgrade", "websocket");
    const req = new Request(`https://kotone-presence.hisameria.com${path}`, {
      ...init,
      headers,
    });
    return worker.fetch(req, env);
  };

  const wsFromResponse = (res: Response): FakeWebSocket => {
    const ws = (res as unknown as { webSocket?: FakeWebSocket }).webSocket;
    if (!ws) throw new Error(`expected 101 WebSocket response, got ${res.status}`);
    return ws;
  };

  return { env, pairingNs, pcNs, advance, call, wsFromResponse, sleeps, now: () => currentTime };
}

async function flushMicrotasks(): Promise<void> {
  for (let i = 0; i < 4; i++) {
    await new Promise((resolve) => setTimeout(resolve, 0));
  }
}

const HOST_1 = "11111111-1111-4111-8111-111111111111";
const PAIR_1 = "22222222-2222-4222-8222-222222222222";
const PAIR_2 = "33333333-3333-4333-8333-333333333333";

const HOST_SECRET_1 = b64u(32, 0x11);
const PHONE_TOKEN_1 = b64u(32, 0x22);
const PHONE_TOKEN_2 = b64u(32, 0x33);
const SALT = b64u(16, 0xaa);
const SRP_B = b64u(384, 0xbb);
const SRP_A = b64u(384, 0xcc);
const SRP_M1 = b64u(32, 0xdd);
const SRP_M2 = b64u(32, 0xee);
const WRAP_NONCE = b64u(12, 0x55);
const WRAP_CT = b64u(64, 0x66);
const PRESENCE_NONCE = b64u(12, 0x77);
const PRESENCE_CT = b64u(128, 0x88);

describe("Kotone Discord Presence Relay", () => {
  beforeEach(() => {
    resetIpRateLimitsForTests();
  });

  async function completePairing(
    h: ReturnType<typeof createHarness>,
    opts: {
      hostId?: string;
      hostSecret?: string;
      sessionCode?: string;
      pairId?: string;
      phoneToken?: string;
      ip?: string;
    } = {},
  ) {
    const hostId = opts.hostId ?? HOST_1;
    const hostSecret = opts.hostSecret ?? HOST_SECRET_1;
    const sessionCode = opts.sessionCode ?? "AB23";
    const pairId = opts.pairId ?? PAIR_1;
    const phoneToken = opts.phoneToken ?? PHONE_TOKEN_1;
    const ip = opts.ip ?? "198.51.100.1";

    const wsRes = await h.call(`/v1/pair/host?code=${sessionCode}`, {
      upgradeWs: true,
      ip,
    });
    expect(wsRes.status).toBe(101);
    const pcPairWs = h.wsFromResponse(wsRes);

    pcPairWs.send(
      JSON.stringify({
        t: "register",
        pc_host_id: hostId,
        pc_host_secret: hostSecret,
        session_code: sessionCode,
        salt: SALT,
        B: SRP_B,
      }),
    );
    await flushMicrotasks();

    const regMsg = JSON.parse(pcPairWs.received.at(-1)!);
    expect(regMsg).toMatchObject({ t: "registered", session_code: sessionCode });

    const getRes = await h.call(`/v1/pair/${sessionCode}`, { ip: "198.51.100.2" });
    expect(getRes.status).toBe(200);
    expect(await getRes.json()).toEqual({ salt: SALT, B: SRP_B });

    const phoneTokenHash = await sha256Hex(phoneToken);
    const exchangePromise = h.call(`/v1/pair/${sessionCode}/exchange`, {
      method: "POST",
      headers: { "content-type": "application/json" },
      body: JSON.stringify({ A: SRP_A, M1: SRP_M1 }),
      ip: "198.51.100.2",
    });
    await flushMicrotasks();

    const exchangeReq = JSON.parse(pcPairWs.received.at(-1)!);
    expect(exchangeReq).toEqual({ t: "exchange", A: SRP_A, M1: SRP_M1 });

    pcPairWs.send(
      JSON.stringify({
        t: "accept",
        pair_id: pairId,
        phone_token_hash: phoneTokenHash,
        M2: SRP_M2,
        wrap_nonce: WRAP_NONCE,
        wrap_ct: WRAP_CT,
      }),
    );
    await flushMicrotasks();

    const exchangeRes = await exchangePromise;
    expect(exchangeRes.status).toBe(200);
    expect(await exchangeRes.json()).toEqual({
      M2: SRP_M2,
      wrap_nonce: WRAP_NONCE,
      wrap_ct: WRAP_CT,
    });

    const committed = JSON.parse(pcPairWs.received.at(-1)!);
    expect(committed).toEqual({ t: "committed", pair_id: pairId });

    return { hostId, hostSecret, pairId, phoneToken };
  }

  it("completes pairing, forwards encrypted presence to PC WS, enforces monotonic seq, and never persists playback ciphertext", async () => {
    const h = createHarness();
    const { hostId, hostSecret, pairId, phoneToken } = await completePairing(h);

    // Connect PC WebSocket
    const pcRes = await h.call(`/v1/hosts/${hostId}/pc?pair_id=${pairId}`, {
      upgradeWs: true,
      headers: { authorization: `Bearer ${hostSecret}` },
    });
    expect(pcRes.status).toBe(101);
    const pcWs = h.wsFromResponse(pcRes);
    expect(JSON.parse(pcWs.received[0]!)).toEqual({ t: "ready", pair_id: pairId });

    // Publish encrypted presence
    const seq1 = 1_766_700_001_000;
    const put1 = await h.call(`/v1/hosts/${hostId}/pairs/${pairId}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${phoneToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: seq1, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(put1.status).toBe(200);
    expect(await put1.json()).toEqual({ ok: true, pc_connected: true });

    const pushed = JSON.parse(pcWs.received.at(-1)!);
    expect(pushed).toEqual({
      t: "presence",
      pair_id: pairId,
      v: 1,
      seq: seq1,
      nonce: PRESENCE_NONCE,
      ct: PRESENCE_CT,
      age_ms: 0,
      remaining_ttl_ms: PRESENCE_TTL_MS,
    });

    // Replay with same or lower seq is rejected (409)
    const replay = await h.call(`/v1/hosts/${hostId}/pairs/${pairId}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${phoneToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: seq1, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(replay.status).toBe(409);

    // Verify playback ciphertext is NEVER persisted in durable storage
    const pcEntry = h.pcNs.instances.get(hostId)!;
    const dumpedStorage = JSON.stringify(Array.from(pcEntry.storage.data.entries()));
    expect(dumpedStorage).not.toContain(PRESENCE_CT);
    expect(dumpedStorage).not.toContain(PRESENCE_NONCE);

    // Verify pairing session was immediately destroyed after commit
    const postGet = await h.call("/v1/pair/AB23", { ip: "198.51.100.3" });
    expect(postGet.status).toBe(404);
    expect(await postGet.json()).toEqual({ error: "pairing_unavailable" });

    // DELETE presence clears immediately
    const delRes = await h.call(`/v1/hosts/${hostId}/pairs/${pairId}/presence`, {
      method: "DELETE",
      headers: { authorization: `Bearer ${phoneToken}` },
    });
    expect(delRes.status).toBe(200);
    expect(JSON.parse(pcWs.received.at(-1)!)).toEqual({ t: "clear", pair_id: pairId });
  });

  it("delivers reduced remaining_ttl_ms on PC reconnect and never delivers envelopes with age_ms >= 90s", async () => {
    const h = createHarness();
    const { hostId, hostSecret, pairId, phoneToken } = await completePairing(h);

    const put = await h.call(`/v1/hosts/${hostId}/pairs/${pairId}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${phoneToken}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 100, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(put.status).toBe(200);
    expect(await put.json()).toEqual({ ok: true, pc_connected: false });

    // Advance 89s (just before TTL): PC reconnect gets age_ms = 89_000, remaining_ttl_ms = 1_000
    await h.advance(89_000);
    const pcRes1 = await h.call(`/v1/hosts/${hostId}/pc?pair_id=${pairId}`, {
      upgradeWs: true,
      headers: { authorization: `Bearer ${hostSecret}` },
    });
    expect(pcRes1.status).toBe(101);
    const pcWs1 = h.wsFromResponse(pcRes1);
    expect(JSON.parse(pcWs1.received[1]!)).toMatchObject({
      t: "presence",
      age_ms: 89_000,
      remaining_ttl_ms: 1_000,
    });

    // Advance 1s more (90s total): alarm clears in-memory presence & pushes clear
    await h.advance(1_000);
    expect(JSON.parse(pcWs1.received.at(-1)!)).toEqual({ t: "clear", pair_id: pairId });

    // New PC reconnect receives ONLY ready, NO stale presence
    const pcRes2 = await h.call(`/v1/hosts/${hostId}/pc?pair_id=${pairId}`, {
      upgradeWs: true,
      headers: { authorization: `Bearer ${hostSecret}` },
    });
    const pcWs2 = h.wsFromResponse(pcRes2);
    expect(pcWs2.received).toHaveLength(1);
    expect(JSON.parse(pcWs2.received[0]!)).toEqual({ t: "ready", pair_id: pairId });
  });

  it("atomically replaces the old pair when the same PC re-pairs, returning 410 Gone to the old iOS device", async () => {
    const h = createHarness();
    const first = await completePairing(h, {
      sessionCode: "AB23",
      pairId: PAIR_1,
      phoneToken: PHONE_TOKEN_1,
    });

    // First phone publishes
    const okPut = await h.call(`/v1/hosts/${first.hostId}/pairs/${PAIR_1}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_1}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 10, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(okPut.status).toBe(200);

    // Same PC re-pairs with a second iOS device
    await completePairing(h, {
      sessionCode: "CD45",
      pairId: PAIR_2,
      phoneToken: PHONE_TOKEN_2,
      ip: "198.51.100.10",
    });

    // Old iOS device immediately receives 410 Gone
    const oldPut = await h.call(`/v1/hosts/${first.hostId}/pairs/${PAIR_1}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_1}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 11, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(oldPut.status).toBe(410);

    // New iOS device succeeds and seq counter reset cleanly
    const pcWsRes = await h.call(`/v1/hosts/${first.hostId}/pc?pair_id=${PAIR_2}`, {
      upgradeWs: true,
      headers: { authorization: `Bearer ${first.hostSecret}` },
    });
    expect(pcWsRes.status).toBe(101);
    const pcWs = h.wsFromResponse(pcWsRes);

    const newPut = await h.call(`/v1/hosts/${first.hostId}/pairs/${PAIR_2}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_2}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 1, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(newPut.status).toBe(200);
    expect(await newPut.json()).toEqual({ ok: true, pc_connected: true });

    // Stale host revoke for the replaced PAIR_1 returns 410 and keeps PAIR_2 socket & presence intact
    const staleRevoke = await h.call(`/v1/hosts/${first.hostId}/pairs/${PAIR_1}`, {
      method: "DELETE",
      headers: { authorization: `Bearer ${first.hostSecret}` },
    });
    expect(staleRevoke.status).toBe(410);
    expect(pcWs.readyState).toBe(1);
    expect(pcWs.closeEvents).toHaveLength(0);

    // Subsequent update for PAIR_2 still sees pc_connected: true
    const followUp = await h.call(`/v1/hosts/${first.hostId}/pairs/${PAIR_2}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_2}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 2, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(followUp.status).toBe(200);
    expect(await followUp.json()).toEqual({ ok: true, pc_connected: true });

    // Simulate a race where PAIR_2 is replaced right before transaction() runs inside revoke
    const pcEntry = h.pcNs.instances.get(first.hostId)!;
    const origTxn = pcEntry.storage.transaction.bind(pcEntry.storage);
    let intercepted = false;
    pcEntry.storage.transaction = async (fn) => {
      if (!intercepted) {
        intercepted = true;
        const replacementHash = await sha256Hex(b64u(32, 0x44));
        await pcEntry.storage.put("active_pair", {
          pair_id: "44444444-4444-4444-8444-444444444444",
          phone_token_hash: replacementHash,
          created_at: h.now(),
        });
      }
      return origTxn(fn);
    };
    const racedRevoke = await h.call(`/v1/hosts/${first.hostId}/pairs/${PAIR_2}`, {
      method: "DELETE",
      headers: { authorization: `Bearer ${PHONE_TOKEN_2}` },
    });
    expect(racedRevoke.status).toBe(410);
    expect(pcWs.readyState).toBe(1);
    expect(pcWs.closeEvents).toHaveLength(0);
  });

  it("supports revocation from both iOS and PC, notifies connected PC WS with close 4410, and returns 410 thereafter", async () => {
    const h = createHarness();
    const p1 = await completePairing(h, { pairId: PAIR_1, phoneToken: PHONE_TOKEN_1 });

    const pcRes = await h.call(`/v1/hosts/${p1.hostId}/pc?pair_id=${PAIR_1}`, {
      upgradeWs: true,
      headers: { authorization: `Bearer ${p1.hostSecret}` },
    });
    const pcWs = h.wsFromResponse(pcRes);

    // iOS revokes
    const rev1 = await h.call(`/v1/hosts/${p1.hostId}/pairs/${PAIR_1}`, {
      method: "DELETE",
      headers: { authorization: `Bearer ${PHONE_TOKEN_1}` },
    });
    expect(rev1.status).toBe(200);
    expect(JSON.parse(pcWs.received.at(-1)!)).toEqual({ t: "revoked", pair_id: PAIR_1 });
    expect(pcWs.closeEvents.at(-1)?.code).toBe(4410);

    // PC reconnect with old pair_id returns 410
    const pcReconnect = await h.call(`/v1/hosts/${p1.hostId}/pc?pair_id=${PAIR_1}`, {
      upgradeWs: true,
      headers: { authorization: `Bearer ${p1.hostSecret}` },
    });
    expect(pcReconnect.status).toBe(410);

    // Re-pair and revoke from PC side
    const p2 = await completePairing(h, {
      sessionCode: "EF67",
      pairId: PAIR_2,
      phoneToken: PHONE_TOKEN_2,
      ip: "198.51.100.20",
    });
    const rev2 = await h.call(`/v1/hosts/${p2.hostId}/pairs/${PAIR_2}`, {
      method: "DELETE",
      headers: { authorization: `Bearer ${p2.hostSecret}` },
    });
    expect(rev2.status).toBe(200);

    const phoneAfterRevoke = await h.call(`/v1/hosts/${p2.hostId}/pairs/${PAIR_2}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_2}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 1, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(phoneAfterRevoke.status).toBe(410);
  });

  it("enforces IP-independent 3-attempt exchange cap, 5-fetch GET cap, uniform 404/403 responses, and persistent per-PC exponential backoff", async () => {
    const h = createHarness();
    const sessionCode = "GH89";

    const wsRes = await h.call(`/v1/pair/host?code=${sessionCode}`, {
      upgradeWs: true,
      ip: "198.51.100.1",
    });
    const pcPairWs = h.wsFromResponse(wsRes);
    pcPairWs.send(
      JSON.stringify({
        t: "register",
        pc_host_id: HOST_1,
        pc_host_secret: HOST_SECRET_1,
        session_code: sessionCode,
        salt: SALT,
        B: SRP_B,
      }),
    );
    await flushMicrotasks();

    // 3 failed exchanges from 3 DIFFERENT IPs exhaust the session
    for (let i = 1; i <= 3; i++) {
      const exPromise = h.call(`/v1/pair/${sessionCode}/exchange`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ A: SRP_A, M1: SRP_M1 }),
        ip: `203.0.113.${i}`,
      });
      await flushMicrotasks();
      pcPairWs.send(JSON.stringify({ t: "reject" }));
      await flushMicrotasks();
      const exRes = await exPromise;
      expect(exRes.status).toBe(403);
      expect(await exRes.json()).toEqual({ error: "pairing_failed" });
    }

    // Floor delay applied on failures
    expect(h.sleeps.filter((s) => s >= PAIRING_MIN_FAIL_DELAY_MS).length).toBeGreaterThanOrEqual(3);

    // PC notified of session cancellation
    expect(JSON.parse(pcPairWs.received.at(-1)!)).toEqual({
      t: "cancelled",
      reason: "too_many_attempts",
    });

    // Uniform 403 for destroyed session AND nonexistent session AND invalid format
    for (const code of [sessionCode, "ZZZZ", "invalid!!"]) {
      const r = await h.call(`/v1/pair/${code}/exchange`, {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify({ A: SRP_A, M1: SRP_M1 }),
        ip: `203.0.113.99`,
      });
      expect(r.status).toBe(403);
      expect(await r.json()).toEqual({ error: "pairing_failed" });
    }

    // Persistent per-PC exponential backoff blocks immediate new session (3 fails => 120s backoff)
    const blockedWsRes = await h.call("/v1/pair/host?code=JK23", {
      upgradeWs: true,
      ip: "198.51.100.30",
    });
    const blockedWs = h.wsFromResponse(blockedWsRes);
    blockedWs.send(
      JSON.stringify({
        t: "register",
        pc_host_id: HOST_1,
        pc_host_secret: HOST_SECRET_1,
        session_code: "JK23",
        salt: SALT,
        B: SRP_B,
      }),
    );
    await flushMicrotasks();
    const errMsg = JSON.parse(blockedWs.received.at(-1)!);
    expect(errMsg.t).toBe("error");
    expect(errMsg.code).toBe("rate_limited");
    expect(errMsg.retry_after_ms).toBeGreaterThan(60_000);

    // After backoff elapses, PC can start a new session; test GET 5-fetch cap
    await h.advance(121_000);
    const wsRes2 = await h.call("/v1/pair/host?code=JK23", {
      upgradeWs: true,
      ip: "198.51.100.31",
    });
    const pcWs2 = h.wsFromResponse(wsRes2);
    pcWs2.send(
      JSON.stringify({
        t: "register",
        pc_host_id: HOST_1,
        pc_host_secret: HOST_SECRET_1,
        session_code: "JK23",
        salt: SALT,
        B: SRP_B,
      }),
    );
    await flushMicrotasks();

    for (let i = 1; i <= 5; i++) {
      const r = await h.call("/v1/pair/JK23", { ip: `203.0.113.${20 + i}` });
      expect(r.status).toBe(200);
    }
    const sixthGet = await h.call("/v1/pair/JK23", { ip: "203.0.113.26" });
    expect(sixthGet.status).toBe(404);
    expect(await sixthGet.json()).toEqual({ error: "pairing_unavailable" });
    expect(JSON.parse(pcWs2.received.at(-1)!)).toEqual({
      t: "cancelled",
      reason: "too_many_attempts",
    });
  });

  it("expires pairing sessions after 5 minutes and rejects unauthenticated or oversized requests", async () => {
    const h = createHarness();
    const wsRes = await h.call("/v1/pair/host?code=MN45", {
      upgradeWs: true,
      ip: "198.51.100.40",
    });
    const pcWs = h.wsFromResponse(wsRes);
    pcWs.send(
      JSON.stringify({
        t: "register",
        pc_host_id: HOST_1,
        pc_host_secret: HOST_SECRET_1,
        session_code: "MN45",
        salt: SALT,
        B: SRP_B,
      }),
    );
    await flushMicrotasks();

    await h.advance(PAIRING_TTL_MS);
    const expiredGet = await h.call("/v1/pair/MN45", { ip: "198.51.100.41" });
    expect(expiredGet.status).toBe(404);
    expect(await expiredGet.json()).toEqual({ error: "pairing_unavailable" });

    // Oversized body rejected (413)
    const bigRes = await h.call(`/v1/hosts/${HOST_1}/pairs/${PAIR_1}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_1}`,
        "content-type": "application/json",
      },
      body: "x".repeat(5000),
    });
    expect(bigRes.status).toBe(413);

    // Bad token on active pair returns 401
    await completePairing(h, { sessionCode: "PQ67", ip: "198.51.100.42" });
    const badToken = await h.call(`/v1/hosts/${HOST_1}/pairs/${PAIR_1}/presence`, {
      method: "PUT",
      headers: {
        authorization: `Bearer ${PHONE_TOKEN_2}`,
        "content-type": "application/json",
      },
      body: JSON.stringify({ v: 1, seq: 1, nonce: PRESENCE_NONCE, ct: PRESENCE_CT }),
    });
    expect(badToken.status).toBe(401);

    // CORS preflight rejected (405)
    const opt = await h.call("/v1/health", { method: "OPTIONS" });
    expect(opt.status).toBe(405);
  });

  it("cancels previous pending pairing session for the same PC, rejects wrong pc_host_secret, enforces 5-session/10m window and IP rate limit", async () => {
    const h = createHarness();

    const startHost = async (code: string, secret: string, ip: string) => {
      const res = await h.call(`/v1/pair/host?code=${code}`, { upgradeWs: true, ip });
      expect(res.status).toBe(101);
      const ws = h.wsFromResponse(res);
      ws.send(
        JSON.stringify({
          t: "register",
          pc_host_id: HOST_1,
          pc_host_secret: secret,
          session_code: code,
          salt: SALT,
          B: SRP_B,
        }),
      );
      await flushMicrotasks();
      return ws;
    };

    // Start first session
    const ws1 = await startHost("RS23", HOST_SECRET_1, "198.51.100.50");
    expect(JSON.parse(ws1.received.at(-1)!)).toMatchObject({ t: "registered", session_code: "RS23" });

    // Wrong host secret rejected with unauthorized
    const wrongWs = await startHost("TU45", b64u(32, 0x99), "198.51.100.51");
    expect(JSON.parse(wrongWs.received.at(-1)!)).toEqual({ t: "error", code: "unauthorized" });

    // Starting a second session for same PC cancels the first pending session
    const ws2 = await startHost("VW67", HOST_SECRET_1, "198.51.100.52");
    expect(JSON.parse(ws2.received.at(-1)!)).toMatchObject({ t: "registered", session_code: "VW67" });
    expect(JSON.parse(ws1.received.at(-1)!)).toEqual({ t: "cancelled", reason: "replaced" });
    expect((await h.call("/v1/pair/RS23", { ip: "198.51.100.53" })).status).toBe(404);

    // Exhaust 5-session/10-minute per-PC window (sessions 3, 4, 5 succeed; 6th fails with rate_limited)
    await startHost("XY89", HOST_SECRET_1, "198.51.100.54");
    await startHost("ZA23", HOST_SECRET_1, "198.51.100.55");
    await startHost("BC45", HOST_SECRET_1, "198.51.100.56");
    const ws6 = await startHost("DE67", HOST_SECRET_1, "198.51.100.57");
    expect(JSON.parse(ws6.received.at(-1)!)).toMatchObject({ t: "error", code: "rate_limited" });

    // IP rate limit: >10 requests/min from same IP returns 429
    for (let i = 0; i < 10; i++) {
      const r = await h.call("/v1/pair/ZZZZ", { ip: "203.0.113.200" });
      expect(r.status).toBe(404);
    }
    const r11 = await h.call("/v1/pair/ZZZZ", { ip: "203.0.113.200" });
    expect(r11.status).toBe(429);
  });
});
