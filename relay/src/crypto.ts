import { MAX_BODY_BYTES, PAIRING_ALPHABET } from "./types.js";

const UUID_V4_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const HEX_SHA256_RE = /^[0-9a-f]{64}$/;
const B64URL_RE = /^[A-Za-z0-9_-]+$/;

export async function sha256Hex(input: string | Uint8Array): Promise<string> {
  const bytes = typeof input === "string" ? new TextEncoder().encode(input) : input;
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  const digest = await crypto.subtle.digest("SHA-256", copy);
  const out = new Uint8Array(digest);
  let hex = "";
  for (let i = 0; i < out.length; i++) {
    hex += out[i]!.toString(16).padStart(2, "0");
  }
  return hex;
}

/** Constant-time string equality over UTF-8 bytes. */
export function constantTimeEqual(a: string, b: string): boolean {
  const enc = new TextEncoder();
  const ab = enc.encode(a);
  const bb = enc.encode(b);
  const maxLen = Math.max(ab.length, bb.length);
  let diff = ab.length ^ bb.length;
  for (let i = 0; i < maxLen; i++) {
    const av = i < ab.length ? ab[i]! : 0;
    const bv = i < bb.length ? bb[i]! : 0;
    diff |= av ^ bv;
  }
  return diff === 0;
}

export function isValidUuidV4(value: unknown): value is string {
  return typeof value === "string" && UUID_V4_RE.test(value);
}

export function isValidSha256Hex(value: unknown): value is string {
  return typeof value === "string" && HEX_SHA256_RE.test(value);
}

export function isValidSessionCode(value: unknown): value is string {
  if (typeof value !== "string" || value.length !== 4) return false;
  for (let i = 0; i < 4; i++) {
    if (!PAIRING_ALPHABET.includes(value[i]!)) return false;
  }
  return true;
}

/**
 * Validates unpadded Base64url (RFC 4648 section 5) and checks decoded byte length.
 */
export function isValidBase64Url(
  value: unknown,
  opts: { exactBytes?: number; minBytes?: number; maxBytes?: number } = {},
): value is string {
  if (typeof value !== "string" || value.length === 0 || !B64URL_RE.test(value)) {
    return false;
  }
  // Unpadded base64url length mod 4 cannot be 1.
  const rem = value.length % 4;
  if (rem === 1) return false;
  const decodedLen = Math.floor((value.length * 3) / 4);
  if (opts.exactBytes !== undefined && decodedLen !== opts.exactBytes) return false;
  if (opts.minBytes !== undefined && decodedLen < opts.minBytes) return false;
  if (opts.maxBytes !== undefined && decodedLen > opts.maxBytes) return false;
  return true;
}

export function extractBearerToken(req: Request): string | null {
  const auth = req.headers.get("authorization");
  if (!auth) return null;
  const match = /^Bearer\s+([A-Za-z0-9_-]{32,128})$/.exec(auth.trim());
  return match ? match[1]! : null;
}

/**
 * Streams a request body and aborts immediately once `maxBytes` is exceeded,
 * preventing unbounded memory allocation on chunked requests without Content-Length.
 */
export async function readBoundedText(
  req: Request,
  maxBytes = MAX_BODY_BYTES,
): Promise<{ ok: true; text: string } | { ok: false; status: number; error: string }> {
  const contentLength = req.headers.get("content-length");
  if (contentLength !== null) {
    const parsedLen = Number(contentLength);
    if (Number.isFinite(parsedLen) && parsedLen > maxBytes) {
      return { ok: false, status: 413, error: "payload_too_large" };
    }
  }
  if (!req.body) {
    return { ok: true, text: "" };
  }
  const reader = req.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value) {
        total += value.byteLength;
        if (total > maxBytes) {
          await reader.cancel();
          return { ok: false, status: 413, error: "payload_too_large" };
        }
        chunks.push(value);
      }
    }
  } finally {
    reader.releaseLock();
  }
  const merged = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    merged.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return { ok: true, text: new TextDecoder().decode(merged) };
}

/**
 * Reads a JSON request body while strictly enforcing MAX_BODY_BYTES.
 */
export async function readBoundedJson(
  req: Request,
  maxBytes = MAX_BODY_BYTES,
): Promise<{ ok: true; data: Record<string, unknown> } | { ok: false; status: number; error: string }> {
  const body = await readBoundedText(req, maxBytes);
  if (!body.ok) return body;
  try {
    const parsed: unknown = JSON.parse(body.text);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      return { ok: false, status: 400, error: "invalid_json" };
    }
    return { ok: true, data: parsed as Record<string, unknown> };
  } catch {
    return { ok: false, status: 400, error: "invalid_json" };
  }
}
