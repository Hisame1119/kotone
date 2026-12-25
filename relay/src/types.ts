/** Shared protocol constants and runtime types for the Kotone Discord Presence Relay. */

export const PRESENCE_TTL_MS = 90_000;
export const PAIRING_TTL_MS = 5 * 60_000;
export const PAIRING_MAX_GETS = 5;
export const PAIRING_MAX_EXCHANGES = 3;
export const PAIRING_EXCHANGE_TIMEOUT_MS = 15_000;
export const PAIRING_MIN_FAIL_DELAY_MS = 150;

export const PC_PAIR_WINDOW_MS = 10 * 60_000;
export const PC_PAIR_WINDOW_MAX = 5;
export const PC_BACKOFF_STEPS_MS = [30_000, 60_000, 120_000, 300_000] as const;

export const MAX_BODY_BYTES = 4096;
export const MAX_CIPHERTEXT_BYTES = 2500;
export const MIN_CIPHERTEXT_BYTES = 16;
export const IP_PAIR_LIMIT_PER_MIN = 10;
export const IP_PAIR_WINDOW_MS = 60_000;
export const MAX_REVOKED_PAIR_HISTORY = 32;

export const PAIRING_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";

export interface RelayRuntimeHooks {
  now?: () => number;
  sleep?: (ms: number) => Promise<void>;
  createWebSocketPair?: () => [WebSocket, WebSocket];
  webSocketResponse?: (client: WebSocket) => Response;
}

export interface Env {
  PAIRING_SESSIONS: DurableObjectNamespace;
  PC_RELAYS: DurableObjectNamespace;
  /** Optional runtime hooks injected by unit tests. */
  __hooks?: RelayRuntimeHooks;
}

export interface ActivePairRecord {
  pair_id: string;
  phone_token_hash: string;
  created_at: number;
}

export interface PcRateLimitRecord {
  window_start: number;
  window_count: number;
  fail_streak: number;
  backoff_until: number;
  active_session_code: string | null;
}

export interface InMemoryPresenceEnvelope {
  pair_id: string;
  seq: number;
  nonce: string;
  ct: string;
  received_at: number;
}

export function jsonResponse(body: unknown, status = 200, extraHeaders?: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...extraHeaders,
    },
  });
}

export function defaultCreateWebSocketPair(): [WebSocket, WebSocket] {
  const pair = new WebSocketPair();
  const values = Object.values(pair) as [WebSocket, WebSocket];
  return values;
}

export function defaultWebSocketResponse(client: WebSocket): Response {
  return new Response(null, { status: 101, webSocket: client });
}

export function defaultSleep(ms: number): Promise<void> {
  if (ms <= 0) return Promise.resolve();
  return new Promise((resolve) => setTimeout(resolve, ms));
}
