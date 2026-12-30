/** Shared protocol constants, validation helpers, and runtime types for Kotone Listen together relay. */

export const ROOM_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789";
export const ROOM_CODE_LEN = 6;

export const MAX_ROOM_MEMBERS = 16;
/** 512 KiB (>2x headroom over a worst-case 120-track RoomState JSON payload ~223 KB). */
export const MAX_MESSAGE_BYTES = 512 * 1024;
export const MAX_NAME_CHARS = 32;

export const GUEST_RATE_LIMIT = 20;
export const HOST_RATE_LIMIT = 60;
export const RATE_WINDOW_MS = 10_000;

export const PING_RATE_LIMIT = 60;
export const PING_RATE_WINDOW_MS = 60_000;

export const STALE_SWEEP_MS = 30_000;
export const STALE_SOCKET_MS = 90_000;

export const IP_WS_LIMIT_PER_MIN = 30;
export const IP_INVITE_LIMIT_PER_MIN = 60;
export const IP_RATE_WINDOW_MS = 60_000;
export const MAX_TRACKED_IPS = 4096;

/** Best-effort in-memory grace period after the last member disconnects. */
export const EMPTY_GRACE_MS = 3 * 60_000;
/** Maximum idle duration (excluding ping keepalives) before a room is ended automatically. */
export const IDLE_TTL_MS = 6 * 60 * 60_000;

export const DEFAULT_DOWNLOAD_URL = "https://kotone.hisameria.com/#download";

export const VALID_CMD_KINDS = new Set([
  "add",
  "next",
  "toggle",
  "skip",
  "prev",
  "seek",
  "jump",
]);

export interface JamRuntimeHooks {
  now?: () => number;
  createWebSocketPair?: () => [WebSocket, WebSocket];
  webSocketResponse?: (client: WebSocket) => Response;
  schedule?: (fn: () => void, ms: number) => unknown;
  cancelSchedule?: (handle: unknown) => void;
  randomBytes?: (len: number) => Uint8Array;
  randomId?: () => string;
}

export interface Env {
  JAM_ROOMS: DurableObjectNamespace;
  /** Optional runtime hooks injected by unit tests. */
  __hooks?: JamRuntimeHooks;
}

export interface MemberSummary {
  id: string;
  name: string;
}

const textEncoder = new TextEncoder();

export function utf8ByteLength(text: string): number {
  return textEncoder.encode(text).byteLength;
}

/**
 * Normalizes a room code (trimming whitespace and hyphens, uppercasing, and stripping an
 * optional 2-character "JM" prefix on 8-character codes) and validates it against ROOM_ALPHABET.
 */
export function normalizeRoomCode(raw: string | null | undefined): string | null {
  if (typeof raw !== "string") return null;
  let cleaned = "";
  for (let i = 0; i < raw.length; i++) {
    const ch = raw[i]!;
    if (ch === "-" || /\s/.test(ch)) continue;
    cleaned += ch.toUpperCase();
  }
  const key =
    cleaned.length === ROOM_CODE_LEN + 2 && cleaned.startsWith("JM")
      ? cleaned.slice(2)
      : cleaned;
  if (key.length !== ROOM_CODE_LEN) return null;
  for (let i = 0; i < key.length; i++) {
    if (!ROOM_ALPHABET.includes(key[i]!)) return null;
  }
  return key;
}

/**
 * Sanitizes a listener display name by removing control characters, trimming whitespace,
 * and capping length to MAX_NAME_CHARS Unicode code points.
 */
export function sanitizeMemberName(raw: string | null | undefined): string {
  if (typeof raw !== "string") return "Guest";
  const withoutControls = raw.replace(/[\u0000-\u001f\u007f]/g, "").trim();
  if (withoutControls.length === 0) return "Guest";
  const chars = Array.from(withoutControls);
  return chars.slice(0, MAX_NAME_CHARS).join("");
}

export function jsonResponse(
  body: unknown,
  status = 200,
  extraHeaders?: Record<string, string>,
): Response {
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
  return Object.values(pair) as [WebSocket, WebSocket];
}

export function defaultWebSocketResponse(client: WebSocket): Response {
  return new Response(null, { status: 101, webSocket: client });
}
