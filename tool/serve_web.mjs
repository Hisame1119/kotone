import http from 'node:http';
import fs from 'node:fs';
import fsp from 'node:fs/promises';
import path from 'node:path';
import { Readable } from 'node:stream';
import { fileURLToPath } from 'node:url';

import {
  detectSegmentContentType,
  rewriteHlsMediaPlaylist,
  selectBestAudioPlaylistUrl,
} from './hls_proxy.mjs';
import { resolveAllowedLyricsProxyTarget } from './lyrics_proxy.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..');
const DEFAULT_WEB_ROOT = path.resolve(REPO_ROOT, 'build', 'web');

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.wasm': 'application/wasm',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.ico': 'image/x-icon',
  '.ttf': 'font/ttf',
  '.otf': 'font/otf',
  '.woff2': 'font/woff2',
  '.frag': 'application/octet-stream',
  '.opus': 'audio/ogg; codecs=opus',
  '.ogg': 'audio/ogg',
  '.m4a': 'audio/mp4',
  '.mp4': 'audio/mp4',
  '.mp3': 'audio/mpeg',
  '.wav': 'audio/wav',
  '.flac': 'audio/flac',
  '.ttml': 'application/xml; charset=utf-8',
  '.xml': 'application/xml; charset=utf-8',
  '.lrc': 'text/plain; charset=utf-8',
  '.txt': 'text/plain; charset=utf-8',
};

export const YTM_PROXY_HOSTS = Object.freeze({
  music: 'https://music.youtube.com',
  www: 'https://www.youtube.com',
});

export const ALLOWED_INNERTUBE_ENDPOINTS = new Set([
  'browse',
  'search',
  'next',
  'player',
  'navigation/resolve_url',
  'account/account_menu',
  'like/like',
  'like/removelike',
  'playlist/get_add_to_playlist',
  'playlist/create',
  'browse/edit_playlist',
  'playlist/delete',
  'subscription/subscribe',
  'subscription/unsubscribe',
  'feedback',
  'live_chat/get_live_chat',
]);

const ALLOWED_STREAM_HOST_SUFFIXES = [
  'googlevideo.com',
  'googleusercontent.com',
  'ytimg.com',
  'gstatic.com',
  'ggpht.com',
];

const DEFAULT_STREAM_UA =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';
const DEFAULT_WEB_UA =
  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/133.0.0.0 Safari/537.36';

const MAX_PROXY_BODY_BYTES = 2 * 1024 * 1024;
const MAX_LYRICS_PROXY_BYTES = 2 * 1024 * 1024;
const MAX_STREAM_REDIRECTS = 5;
export const GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES = 1024 * 1024;

const ALLOWED_CORS_HEADERS =
  'Content-Type, Range, X-YouTube-Client-Name, X-YouTube-Client-Version, X-Goog-Visitor-Id, X-Ytm-Target-Ua, X-Ytm-Auth-Cookie, X-Ytm-Auth-Header, X-Origin, X-Goog-AuthUser';
const EXPOSED_CORS_HEADERS =
  'Content-Length, Content-Range, Accept-Ranges, Content-Type';

function getMimeType(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  return MIME_TYPES[ext] || 'application/octet-stream';
}

function getCacheControl(filePath) {
  // Deployment file names carry no content hash, so any cached copy can mix
  // assets across deployments. This is a link-only, small-scale deployment:
  // prefer never mixing over saving a re-download on revisit.
  void filePath;
  return 'no-store, no-cache, must-revalidate';
}

function resolveSafePath(webRoot, pathname) {
  let decoded;
  try {
    decoded = decodeURIComponent(pathname);
  } catch {
    return { status: 400 };
  }
  if (decoded.includes('\0')) {
    return { status: 400 };
  }

  const normalizedRel = decoded === '/' ? 'index.html' : decoded.replace(/^\/+/, '');
  const resolved = path.resolve(webRoot, normalizedRel);
  const insideRoot =
    resolved === webRoot || resolved.startsWith(webRoot + path.sep);
  if (!insideRoot) {
    return { status: 403 };
  }
  return { status: 200, filePath: resolved };
}

const ASCII_CONTROL_OR_SPACE_RE = /[\u0000-\u0020\u007F]/;
const OLAK_PLAYLIST_ID_RE = /^OLAK5uy_[A-Za-z0-9_-]+$/;

/**
 * Returns true when `pathname` is a YouTube handle SPA route (`/@<handle>` or
 * `/@<handle>/<subpath>` with at most one dot-free sub-segment).
 *
 * Keeps missing static assets such as `/missing.js`, `/assets/x.png`, and
 * `/@foo/bar.js` returning 404 while allowing dotted handles like
 * `/@t.m.revolution` to fall back to `index.html`.
 */
export function isSpaHandlePath(pathname) {
  if (typeof pathname !== 'string' || !pathname.startsWith('/')) {
    return false;
  }
  let decoded;
  try {
    decoded = decodeURIComponent(pathname);
  } catch {
    return false;
  }
  if (decoded.includes('\0')) return false;
  const trimmed = decoded.endsWith('/') ? decoded.slice(0, -1) : decoded;
  if (!trimmed.startsWith('/@')) return false;
  const segments = trimmed.slice(1).split('/');
  if (segments.length < 1 || segments.length > 2) return false;
  const [handle, sub] = segments;
  if (
    !handle ||
    !handle.startsWith('@') ||
    handle.length < 2 ||
    ASCII_CONTROL_OR_SPACE_RE.test(handle)
  ) {
    return false;
  }
  if (segments.length === 2) {
    if (
      !sub ||
      sub.includes('.') ||
      ASCII_CONTROL_OR_SPACE_RE.test(sub)
    ) {
      return false;
    }
  }
  return true;
}

/**
 * Validates and normalizes the `url` field for `navigation/resolve_url`.
 * Only `https://music.youtube.com` / `https://www.youtube.com` (no port, no
 * credentials) pointing to `/@<handle>` or `/playlist?list=OLAK5uy_...` are
 * accepted.
 */
export function normalizeAllowedResolveUrl(rawUrl) {
  if (typeof rawUrl !== 'string' || rawUrl.length === 0) return null;
  if (/^https?:\/\/[^/?#]+:/i.test(rawUrl)) return null;
  let parsed;
  try {
    parsed = new URL(rawUrl);
  } catch {
    return null;
  }
  if (
    parsed.protocol !== 'https:' ||
    parsed.username ||
    parsed.password ||
    parsed.port !== '' ||
    parsed.hash !== ''
  ) {
    return null;
  }
  const host = parsed.hostname.toLowerCase();
  if (host !== 'music.youtube.com' && host !== 'www.youtube.com') {
    return null;
  }

  let decodedPath;
  try {
    decodedPath = decodeURIComponent(parsed.pathname);
  } catch {
    return null;
  }
  if (decodedPath.includes('\0')) return null;

  if (decodedPath === '/playlist') {
    const entries = [...parsed.searchParams.entries()];
    if (entries.length !== 1 || entries[0][0] !== 'list') return null;
    const listId = entries[0][1];
    if (!OLAK_PLAYLIST_ID_RE.test(listId)) return null;
    return `https://music.youtube.com/playlist?list=${listId}`;
  }

  if (parsed.search !== '') return null;
  const trimmed = decodedPath.endsWith('/')
    ? decodedPath.slice(0, -1)
    : decodedPath;
  if (!trimmed.startsWith('/@')) return null;
  const segments = trimmed.slice(1).split('/');
  if (segments.length !== 1) return null;
  const handle = segments[0];
  if (
    !handle.startsWith('@') ||
    handle.length < 2 ||
    ASCII_CONTROL_OR_SPACE_RE.test(handle)
  ) {
    return null;
  }
  return `https://music.youtube.com/@${encodeURIComponent(handle.slice(1))}`;
}

function isPlainObject(value) {
  return value !== null && typeof value === 'object' && !Array.isArray(value);
}

function parseJsonContentType(headerValue) {
  if (typeof headerValue !== 'string') return false;
  const mediaType = headerValue.split(';')[0].trim().toLowerCase();
  return mediaType === 'application/json';
}

function hasOnlyAllowedResolveUrlQuery(searchParams) {
  const entries = [...searchParams.entries()];
  if (entries.length === 0) return true;
  return (
    entries.length === 1 &&
    entries[0][0] === 'prettyPrint' &&
    entries[0][1] === 'false'
  );
}

function parseByteRange(rangeHeader, totalSize) {
  if (!rangeHeader || !rangeHeader.startsWith('bytes=')) {
    return null;
  }
  const spec = rangeHeader.slice('bytes='.length).trim();
  if (!spec || spec.includes(',')) {
    return { invalid: true };
  }
  const dashIdx = spec.indexOf('-');
  if (dashIdx === -1) {
    return { invalid: true };
  }
  const startRaw = spec.slice(0, dashIdx).trim();
  const endRaw = spec.slice(dashIdx + 1).trim();

  if (!startRaw && !endRaw) {
    return { invalid: true };
  }

  let start;
  let end;
  if (!startRaw) {
    const suffixLen = Number(endRaw);
    if (!Number.isInteger(suffixLen) || suffixLen <= 0 || totalSize <= 0) {
      return { invalid: true };
    }
    start = Math.max(0, totalSize - suffixLen);
    end = totalSize - 1;
  } else {
    start = Number(startRaw);
    end = endRaw ? Number(endRaw) : totalSize - 1;
    if (
      !Number.isInteger(start) ||
      !Number.isInteger(end) ||
      start < 0 ||
      end < start ||
      start >= totalSize
    ) {
      return { invalid: true };
    }
    end = Math.min(end, totalSize - 1);
  }

  return { invalid: false, start, end };
}

export function isAllowedStreamHostname(hostname) {
  const lower = String(hostname || '').toLowerCase();
  return ALLOWED_STREAM_HOST_SUFFIXES.some(
    (suffix) => lower === suffix || lower.endsWith('.' + suffix),
  );
}

export function parseAllowedHttpsStreamUrl(rawUrl) {
  let targetUrl;
  try {
    targetUrl = new URL(rawUrl);
  } catch {
    return null;
  }
  if (
    targetUrl.protocol !== 'https:' ||
    !targetUrl.hostname ||
    targetUrl.username ||
    targetUrl.password ||
    !isAllowedStreamHostname(targetUrl.hostname)
  ) {
    return { forbidden: true, url: targetUrl };
  }
  return { forbidden: false, url: targetUrl };
}

/**
 * Resolves the Range header to forward for a stream-proxy request.
 *
 * googlevideo.com `/videoplayback` streams reject open-ended (`bytes=0-`),
 * missing, and >1 MiB Range requests with 403 while accepting bounded
 * <=1 MiB chunks and returning standard HTTP 206 Partial Content, so
 * browsers fetch subsequent chunks and seek normally. This resolver:
 * - synthesizes `bytes=0-1048575` for a missing Range on GET (HEAD is left
 *   alone so full-length probes keep working),
 * - clamps open-ended / oversized / suffix ranges to a 1 MiB chunk,
 * - clamps a closed range end to `clen - 1` when it overshoots,
 * - reports `unsatisfiable` when a well-formed start is at or beyond a
 *   valid `clen`, so the handler can answer 416 locally.
 * Malformed ranges, multi-ranges, `bytes=-0`, unsafe-integer starts, and
 * invalid `clen` values pass through unchanged for upstream handling.
 * Segment routes and non-googlevideo hosts always pass through.
 *
 * Returns { kind: 'passthrough' | 'range', range } or
 * { kind: 'unsatisfiable', clen }.
 */
export function resolveUpstreamStreamRange(
  rangeHeader,
  targetUrl,
  {
    isSegmentRoute = false,
    method = 'GET',
    maxChunkBytes = GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES,
  } = {},
) {
  const trimmed =
    typeof rangeHeader === 'string' && rangeHeader.trim().length > 0
      ? rangeHeader.trim()
      : null;
  if (isSegmentRoute || !targetUrl) {
    return { kind: 'passthrough', range: trimmed };
  }
  const host = String(targetUrl.hostname || '').toLowerCase();
  const isGoogleVideo =
    host === 'googlevideo.com' || host.endsWith('.googlevideo.com');
  if (!isGoogleVideo || targetUrl.pathname !== '/videoplayback') {
    return { kind: 'passthrough', range: trimmed };
  }
  const clenRaw = targetUrl.searchParams?.get('clen');
  let clen = null;
  if (clenRaw && /^\d+$/.test(clenRaw)) {
    const parsed = Number(clenRaw);
    if (Number.isSafeInteger(parsed) && parsed > 0) {
      clen = parsed;
    }
  }
  if (trimmed === null) {
    if (String(method).toUpperCase() !== 'GET') {
      return { kind: 'passthrough', range: null };
    }
    const end =
      clen === null
        ? maxChunkBytes - 1
        : Math.min(maxChunkBytes, clen) - 1;
    return { kind: 'range', range: `bytes=0-${end}` };
  }
  const suffixMatch = trimmed.match(/^bytes=-(\d+)$/i);
  if (suffixMatch) {
    const suffix = Number(suffixMatch[1]);
    if (!Number.isSafeInteger(suffix) || suffix <= 0) {
      return { kind: 'passthrough', range: trimmed };
    }
    if (suffix <= maxChunkBytes) {
      return { kind: 'passthrough', range: trimmed };
    }
    if (clen === null) {
      return { kind: 'range', range: `bytes=-${maxChunkBytes}` };
    }
    const start = Math.max(0, clen - maxChunkBytes);
    return { kind: 'range', range: `bytes=${start}-${clen - 1}` };
  }
  const match = trimmed.match(/^bytes=(\d+)-(\d*)$/i);
  if (!match) {
    return { kind: 'passthrough', range: trimmed };
  }
  const start = Number(match[1]);
  if (!Number.isSafeInteger(start) || start < 0) {
    return { kind: 'passthrough', range: trimmed };
  }
  const endRaw = match[2];
  let requestedEnd = null;
  if (endRaw.length > 0) {
    requestedEnd = Number(endRaw);
    if (!Number.isSafeInteger(requestedEnd) || requestedEnd < start) {
      return { kind: 'passthrough', range: trimmed };
    }
  }
  if (clen !== null && start >= clen) {
    return { kind: 'unsatisfiable', clen };
  }
  let end =
    requestedEnd === null
      ? start + maxChunkBytes - 1
      : Math.min(requestedEnd, start + maxChunkBytes - 1);
  if (clen !== null) {
    end = Math.min(end, clen - 1);
  }
  if (requestedEnd !== null && end === requestedEnd) {
    return { kind: 'passthrough', range: trimmed };
  }
  return { kind: 'range', range: `bytes=${start}-${end}` };
}

/**
 * Backwards-compatible wrapper returning only the Range string to forward
 * (null when there is nothing to forward or the range is unsatisfiable).
 */
export function clampUpstreamStreamRange(rangeHeader, targetUrl, options = {}) {
  const resolved = resolveUpstreamStreamRange(rangeHeader, targetUrl, options);
  return resolved.kind === 'unsatisfiable' ? null : resolved.range;
}

/**
 * Validates optional development CORS origin.
 * Only exact loopback HTTP origins (`http://localhost[:port]` or
 * `http://127.0.0.1[:port]`) are accepted; `*` and non-loopback origins are
 * rejected so a misconfiguration cannot open CORS in production.
 */
export function parseAllowedLoopbackOrigin(raw) {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  if (!trimmed || trimmed === '*') return null;
  let parsed;
  try {
    parsed = new URL(trimmed);
  } catch {
    return null;
  }
  if (parsed.protocol !== 'http:') return null;
  if (parsed.hostname !== 'localhost' && parsed.hostname !== '127.0.0.1') {
    return null;
  }
  if (parsed.username || parsed.password) return null;
  if (parsed.pathname !== '/' || parsed.search || parsed.hash) return null;
  if (trimmed !== parsed.origin) return null;
  return parsed.origin;
}

function buildApiHeaders(req, allowedCorsOrigin, extra = {}) {
  const headers = {
    'Cache-Control': 'no-store, no-cache, must-revalidate',
    'X-Content-Type-Options': 'nosniff',
    'X-Robots-Tag': 'noindex, nofollow',
    ...extra,
  };
  const reqOrigin = typeof req?.headers?.origin === 'string' ? req.headers.origin : '';
  if (allowedCorsOrigin && reqOrigin === allowedCorsOrigin) {
    headers['Access-Control-Allow-Origin'] = allowedCorsOrigin;
    headers.Vary = headers.Vary ? `${headers.Vary}, Origin` : 'Origin';
    headers['Access-Control-Allow-Methods'] = 'GET, HEAD, POST, DELETE, OPTIONS';
    headers['Access-Control-Allow-Headers'] = ALLOWED_CORS_HEADERS;
    headers['Access-Control-Expose-Headers'] = EXPOSED_CORS_HEADERS;
  }
  return headers;
}

function sendJson(req, res, allowedCorsOrigin, statusCode, payload, extra = {}) {
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  res.writeHead(
    statusCode,
    buildApiHeaders(req, allowedCorsOrigin, {
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': String(body.length),
      ...extra,
    }),
  );
  res.end(body);
}

function readRequestBody(req, maxBytes = MAX_PROXY_BODY_BYTES) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let total = 0;
    req.on('data', (chunk) => {
      total += chunk.length;
      if (total > maxBytes) {
        reject(new Error('PAYLOAD_TOO_LARGE'));
        req.destroy();
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => resolve(Buffer.concat(chunks)));
    req.on('error', reject);
  });
}

function writeChunkWithBackpressure(res, chunk) {
  return new Promise((resolve) => {
    if (res.writableEnded || res.destroyed) {
      resolve(false);
      return;
    }
    const ok = res.write(chunk);
    if (ok) {
      resolve(true);
      return;
    }
    const onDrain = () => {
      cleanup();
      resolve(true);
    };
    const onClose = () => {
      cleanup();
      resolve(false);
    };
    const cleanup = () => {
      res.off('drain', onDrain);
      res.off('close', onClose);
      res.off('error', onClose);
    };
    res.once('drain', onDrain);
    res.once('close', onClose);
    res.once('error', onClose);
  });
}

/**
 * Fetches an allowlisted HTTPS stream/HLS URL while validating every 3xx
 * redirect hop against the stream host allowlist.
 */
async function fetchAllowlistedStream(initialUrl, init, fetchImpl) {
  let currentUrl = initialUrl;
  for (let hop = 0; hop <= MAX_STREAM_REDIRECTS; hop++) {
    const response = await fetchImpl(currentUrl.toString(), {
      ...init,
      redirect: 'manual',
    });
    if (response.status < 300 || response.status >= 400) {
      return { ok: true, response, finalUrl: currentUrl };
    }
    try {
      await response.body?.cancel();
    } catch {}
    if (hop >= MAX_STREAM_REDIRECTS) {
      return { ok: false, status: 502, message: 'Too many upstream redirects' };
    }
    const location = response.headers.get('location');
    if (!location) {
      return { ok: false, status: 502, message: 'Missing redirect location' };
    }
    let nextRaw;
    try {
      nextRaw = new URL(location, currentUrl).toString();
    } catch {
      return { ok: false, status: 502, message: 'Invalid redirect location' };
    }
    const parsedNext = parseAllowedHttpsStreamUrl(nextRaw);
    if (!parsedNext || parsedNext.forbidden) {
      return { ok: false, status: 403, message: 'Forbidden redirect host' };
    }
    currentUrl = parsedNext.url;
  }
  return { ok: false, status: 502, message: 'Too many upstream redirects' };
}

export function createWebServer({
  webRoot = DEFAULT_WEB_ROOT,
  allowedCorsOrigin = null,
  fetchImpl = globalThis.fetch,
  logStreamProxy = (line) => console.log(line),
} = {}) {
  const resolvedWebRoot = path.resolve(webRoot);
  const validatedCorsOrigin = parseAllowedLoopbackOrigin(allowedCorsOrigin);

  // Server-managed shared sessions are intentionally disabled for the link-only
  // web edition; optional sign-in is browser-local cookie auth per visitor.
  function handleAuthApi(req, res, parsedUrl) {
    const method = (req.method || 'GET').toUpperCase();
    if (method === 'OPTIONS') {
      res.writeHead(204, buildApiHeaders(req, validatedCorsOrigin));
      res.end();
      return;
    }
    if (parsedUrl.pathname === '/api/auth/session' && method === 'GET') {
      sendJson(req, res, validatedCorsOrigin, 200, {
        available: false,
        signedIn: false,
      });
      return;
    }
    sendJson(req, res, validatedCorsOrigin, 403, {
      available: false,
      signedIn: false,
      error: 'Server-side auth is disabled',
    });
  }

  async function handleYtmProxy(req, res, parsedUrl) {
    const method = (req.method || 'GET').toUpperCase();
    if (method === 'OPTIONS') {
      res.writeHead(204, buildApiHeaders(req, validatedCorsOrigin));
      res.end();
      return;
    }
    if (method !== 'POST') {
      res.writeHead(
        405,
        buildApiHeaders(req, validatedCorsOrigin, {
          Allow: 'POST, OPTIONS',
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Method Not Allowed');
      return;
    }

    const match = parsedUrl.pathname.match(
      /^\/api\/ytm-proxy\/(music|www)\/youtubei\/v1\/([a-z_/]+)$/,
    );
    if (!match) {
      res.writeHead(
        403,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'application/json; charset=utf-8',
        }),
      );
      res.end(JSON.stringify({ error: 'Forbidden InnerTube proxy route' }));
      return;
    }

    const [, hostAlias, endpoint] = match;
    if (!ALLOWED_INNERTUBE_ENDPOINTS.has(endpoint)) {
      res.writeHead(
        403,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'application/json; charset=utf-8',
        }),
      );
      res.end(JSON.stringify({ error: 'Forbidden InnerTube endpoint' }));
      return;
    }

    const targetOrigin = YTM_PROXY_HOSTS[hostAlias];
    let targetUrl = `${targetOrigin}/youtubei/v1/${endpoint}${parsedUrl.search}`;

    let body;
    try {
      body = await readRequestBody(req);
    } catch (err) {
      res.writeHead(
        err?.message === 'PAYLOAD_TOO_LARGE' ? 413 : 400,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'application/json; charset=utf-8',
        }),
      );
      res.end(JSON.stringify({ error: 'Invalid request body' }));
      return;
    }

    let upstreamContentType = req.headers['content-type'] || 'application/json';
    if (endpoint === 'navigation/resolve_url') {
      if (
        hostAlias !== 'music' ||
        !parseJsonContentType(req.headers['content-type']) ||
        !hasOnlyAllowedResolveUrlQuery(parsedUrl.searchParams)
      ) {
        sendJson(req, res, validatedCorsOrigin, 403, {
          error: 'Forbidden resolve_url request',
        });
        return;
      }
      let parsedBody;
      try {
        parsedBody = JSON.parse(body.toString('utf8'));
      } catch {
        sendJson(req, res, validatedCorsOrigin, 400, {
          error: 'Invalid resolve_url JSON body',
        });
        return;
      }
      if (!isPlainObject(parsedBody)) {
        sendJson(req, res, validatedCorsOrigin, 403, {
          error: 'Forbidden resolve_url payload',
        });
        return;
      }
      if (
        parsedBody.context !== undefined &&
        !isPlainObject(parsedBody.context)
      ) {
        sendJson(req, res, validatedCorsOrigin, 403, {
          error: 'Forbidden resolve_url context',
        });
        return;
      }
      const normalizedUrl = normalizeAllowedResolveUrl(parsedBody.url);
      if (!normalizedUrl) {
        sendJson(req, res, validatedCorsOrigin, 403, {
          error: 'Forbidden resolve_url target',
        });
        return;
      }
      const rebuilt = {
        ...(parsedBody.context !== undefined
          ? { context: parsedBody.context }
          : {}),
        url: normalizedUrl,
      };
      body = Buffer.from(JSON.stringify(rebuilt), 'utf8');
      upstreamContentType = 'application/json; charset=utf-8';
      targetUrl = `${targetOrigin}/youtubei/v1/navigation/resolve_url?prettyPrint=false`;
    }

    const headers = {
      'Content-Type': upstreamContentType,
      Accept: '*/*',
      'Accept-Language': 'ja-JP,ja;q=0.9,en-US;q=0.8,en;q=0.7',
      'User-Agent': req.headers['x-ytm-target-ua'] || DEFAULT_WEB_UA,
      Origin: targetOrigin,
      Referer: `${targetOrigin}/`,
    };

    for (const key of [
      'x-youtube-client-name',
      'x-youtube-client-version',
      'x-goog-visitor-id',
      'x-goog-authuser',
    ]) {
      const value = req.headers[key];
      if (typeof value === 'string' && value.length > 0) {
        headers[key] = value;
      }
    }

    // Forward only visitor-supplied credentials; never inject server-side auth.
    if (
      typeof req.headers['x-ytm-auth-cookie'] === 'string' &&
      req.headers['x-ytm-auth-cookie'].length > 0
    ) {
      headers.Cookie = req.headers['x-ytm-auth-cookie'];
      if (
        typeof req.headers['x-ytm-auth-header'] === 'string' &&
        req.headers['x-ytm-auth-header'].length > 0
      ) {
        headers.Authorization = req.headers['x-ytm-auth-header'];
      }
    }

    const controller = new AbortController();
    const abortUpstream = () => {
      if (!res.writableEnded) {
        controller.abort();
      }
    };
    res.on('close', abortUpstream);

    try {
      // Never follow redirects automatically so Cookie/Authorization cannot be
      // forwarded to another host or non-HTTPS destination.
      const upstream = await fetchImpl(targetUrl, {
        method: 'POST',
        headers,
        body,
        redirect: 'manual',
        signal: controller.signal,
      });

      if (upstream.status >= 300 && upstream.status < 400) {
        try {
          await upstream.body?.cancel();
        } catch {}
        sendJson(req, res, validatedCorsOrigin, 502, {
          error: 'Unexpected upstream redirect',
        });
        return;
      }

      const respBuf = Buffer.from(await upstream.arrayBuffer());
      res.writeHead(
        upstream.status,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type':
            upstream.headers.get('content-type') ||
            'application/json; charset=utf-8',
          'Content-Length': String(respBuf.length),
        }),
      );
      res.end(respBuf);
    } catch (err) {
      if (res.writableEnded || err?.name === 'AbortError') return;
      sendJson(req, res, validatedCorsOrigin, 502, {
        error: 'Upstream InnerTube request failed',
      });
    }
  }

  async function handleHlsProxy(req, res, parsedUrl) {
    const method = (req.method || 'GET').toUpperCase();
    if (method === 'OPTIONS') {
      res.writeHead(204, buildApiHeaders(req, validatedCorsOrigin));
      res.end();
      return;
    }
    if (method !== 'GET' && method !== 'HEAD') {
      res.writeHead(
        405,
        buildApiHeaders(req, validatedCorsOrigin, {
          Allow: 'GET, HEAD, OPTIONS',
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Method Not Allowed');
      return;
    }

    const targetRaw = parsedUrl.searchParams.get('url');
    if (!targetRaw) {
      res.writeHead(
        400,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Missing url query parameter');
      return;
    }

    const parsedTarget = parseAllowedHttpsStreamUrl(targetRaw);
    if (!parsedTarget) {
      res.writeHead(
        400,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Invalid url query parameter');
      return;
    }
    if (parsedTarget.forbidden) {
      res.writeHead(
        403,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Forbidden stream host');
      return;
    }

    const upstreamHeaders = {
      'User-Agent': req.headers['x-ytm-target-ua'] || DEFAULT_STREAM_UA,
      Accept: '*/*',
    };

    const controller = new AbortController();
    const abortUpstream = () => {
      if (!res.writableEnded) {
        controller.abort();
      }
    };
    res.on('close', abortUpstream);

    try {
      const masterResult = await fetchAllowlistedStream(
        parsedTarget.url,
        {
          method: 'GET',
          headers: upstreamHeaders,
          signal: controller.signal,
        },
        fetchImpl,
      );
      if (!masterResult.ok) {
        res.writeHead(
          masterResult.status,
          buildApiHeaders(req, validatedCorsOrigin, {
            'Content-Type': 'text/plain; charset=utf-8',
          }),
        );
        res.end(masterResult.message);
        return;
      }

      const masterResp = masterResult.response;
      if (!masterResp.ok) {
        res.writeHead(
          masterResp.status,
          buildApiHeaders(req, validatedCorsOrigin, {
            'Content-Type': 'text/plain; charset=utf-8',
          }),
        );
        res.end('Upstream HLS manifest fetch failed');
        return;
      }

      const masterText = await masterResp.text();
      let mediaBaseUrl = masterResult.finalUrl.toString();
      let mediaText = masterText;

      const audioPlaylistUrl = selectBestAudioPlaylistUrl(
        masterText,
        mediaBaseUrl,
      );
      if (audioPlaylistUrl) {
        const parsedAudio = parseAllowedHttpsStreamUrl(audioPlaylistUrl);
        if (!parsedAudio || parsedAudio.forbidden) {
          res.writeHead(
            403,
            buildApiHeaders(req, validatedCorsOrigin, {
              'Content-Type': 'text/plain; charset=utf-8',
            }),
          );
          res.end('Forbidden HLS playlist host');
          return;
        }
        const mediaResult = await fetchAllowlistedStream(
          parsedAudio.url,
          {
            method: 'GET',
            headers: upstreamHeaders,
            signal: controller.signal,
          },
          fetchImpl,
        );
        if (!mediaResult.ok) {
          res.writeHead(
            mediaResult.status,
            buildApiHeaders(req, validatedCorsOrigin, {
              'Content-Type': 'text/plain; charset=utf-8',
            }),
          );
          res.end(mediaResult.message);
          return;
        }
        const mediaResp = mediaResult.response;
        if (!mediaResp.ok) {
          res.writeHead(
            mediaResp.status,
            buildApiHeaders(req, validatedCorsOrigin, {
              'Content-Type': 'text/plain; charset=utf-8',
            }),
          );
          res.end('Upstream HLS audio playlist fetch failed');
          return;
        }
        mediaBaseUrl = mediaResult.finalUrl.toString();
        mediaText = await mediaResp.text();
      }

      const rewritten = rewriteHlsMediaPlaylist(mediaText, mediaBaseUrl, {
        isAllowedUrl: (candidate) => {
          const check = parseAllowedHttpsStreamUrl(candidate);
          return Boolean(check && !check.forbidden);
        },
      });
      const body = Buffer.from(rewritten, 'utf8');
      res.writeHead(
        200,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'application/vnd.apple.mpegurl; charset=utf-8',
          'Content-Length': String(body.length),
        }),
      );
      if (method === 'HEAD') {
        res.end();
        return;
      }
      res.end(body);
    } catch (err) {
      if (res.writableEnded || err?.name === 'AbortError') return;
      res.writeHead(
        502,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Upstream HLS request failed');
    }
  }

  async function handleStreamProxy(req, res, parsedUrl) {
    const method = (req.method || 'GET').toUpperCase();
    // Exactly one masked log line per stream-proxy response, for playback
    // diagnosis. Never logs the target URL, query, host, IP, or headers
    // beyond a normalized Range value.
    const logStartedAt = Date.now();
    const logStartBytes = req.socket?.bytesWritten || 0;
    const rawRange =
      typeof req.headers.range === 'string' ? req.headers.range.trim() : '';
    const logRange = /^bytes=[0-9-]{1,40}$/.test(rawRange)
      ? rawRange
      : rawRange
        ? 'other'
        : '-';
    let logDone = false;
    const writeStreamLog = (aborted) => {
      if (logDone) return;
      logDone = true;
      try {
        const route =
          parsedUrl.pathname === '/api/stream-proxy/seg.aac'
            ? 'seg.aac'
            : 'stream-proxy';
        const bytes = Math.max(
          0,
          (req.socket?.bytesWritten || 0) - logStartBytes,
        );
        logStreamProxy(
          `[stream-proxy] route=${route} method=${method} range=${logRange} ` +
            `status=${res.statusCode} bytes=${bytes} ` +
            `ms=${Date.now() - logStartedAt}${aborted ? ' aborted=1' : ''}`,
        );
      } catch {}
    };
    res.on('finish', () => writeStreamLog(false));
    res.on('close', () => writeStreamLog(!res.writableEnded));
    if (method === 'OPTIONS') {
      res.writeHead(204, buildApiHeaders(req, validatedCorsOrigin));
      res.end();
      return;
    }
    if (method !== 'GET' && method !== 'HEAD') {
      res.writeHead(
        405,
        buildApiHeaders(req, validatedCorsOrigin, {
          Allow: 'GET, HEAD, OPTIONS',
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Method Not Allowed');
      return;
    }

    const targetRaw = parsedUrl.searchParams.get('url');
    if (!targetRaw) {
      res.writeHead(
        400,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Missing url query parameter');
      return;
    }

    const parsedTarget = parseAllowedHttpsStreamUrl(targetRaw);
    if (!parsedTarget) {
      res.writeHead(
        400,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Invalid url query parameter');
      return;
    }
    if (parsedTarget.forbidden) {
      res.writeHead(
        403,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Forbidden stream host');
      return;
    }

    const isSegmentRoute = parsedUrl.pathname === '/api/stream-proxy/seg.aac';

    const upstreamHeaders = {
      'User-Agent': req.headers['x-ytm-target-ua'] || DEFAULT_STREAM_UA,
      Accept: '*/*',
    };
    const resolvedRange = resolveUpstreamStreamRange(
      req.headers.range,
      parsedTarget.url,
      { isSegmentRoute, method },
    );
    if (resolvedRange.kind === 'unsatisfiable') {
      res.writeHead(
        416,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
          'Content-Range': `bytes */${resolvedRange.clen}`,
          'Accept-Ranges': 'bytes',
          'Content-Length': '0',
          'Cache-Control': 'no-store, no-cache, must-revalidate',
        }),
      );
      res.end();
      return;
    }
    if (resolvedRange.range) {
      upstreamHeaders.Range = resolvedRange.range;
    }

    const controller = new AbortController();
    const abortUpstream = () => {
      if (!res.writableEnded) {
        controller.abort();
      }
    };
    res.on('close', abortUpstream);

    try {
      const fetchResult = await fetchAllowlistedStream(
        parsedTarget.url,
        {
          method,
          headers: upstreamHeaders,
          signal: controller.signal,
        },
        fetchImpl,
      );
      if (!fetchResult.ok) {
        res.writeHead(
          fetchResult.status,
          buildApiHeaders(req, validatedCorsOrigin, {
            'Content-Type': 'text/plain; charset=utf-8',
          }),
        );
        res.end(fetchResult.message);
        return;
      }

      const upstream = fetchResult.response;
      const targetHostLower = fetchResult.finalUrl.hostname.toLowerCase();
      const isImageHost =
        targetHostLower === 'ytimg.com' ||
        targetHostLower.endsWith('.ytimg.com') ||
        targetHostLower === 'googleusercontent.com' ||
        targetHostLower.endsWith('.googleusercontent.com') ||
        targetHostLower === 'gstatic.com' ||
        targetHostLower.endsWith('.gstatic.com') ||
        targetHostLower === 'ggpht.com' ||
        targetHostLower.endsWith('.ggpht.com');

      const upstreamCt = upstream.headers.get('content-type');
      const cleanedUpstreamCt = (upstreamCt || '')
        .split(';')[0]
        .trim()
        .toLowerCase();
      const needsSegmentSniff =
        isSegmentRoute &&
        (!cleanedUpstreamCt || cleanedUpstreamCt === 'application/octet-stream');

      const responseHeaders = buildApiHeaders(req, validatedCorsOrigin, {
        'Content-Type': isSegmentRoute
          ? detectSegmentContentType(null, upstreamCt, 'audio/aac')
          : upstreamCt || 'application/octet-stream',
        'Accept-Ranges': upstream.headers.get('accept-ranges') || 'bytes',
        'Cache-Control': isImageHost
          ? 'private, max-age=600'
          : 'no-store, no-cache, must-revalidate',
      });
      for (const h of ['content-length', 'content-range']) {
        const value = upstream.headers.get(h);
        if (value) {
          responseHeaders[h] = value;
        }
      }

      if (method === 'HEAD' || !upstream.body) {
        res.writeHead(upstream.status, responseHeaders);
        res.end();
        return;
      }

      if (needsSegmentSniff) {
        const reader = upstream.body.getReader();
        try {
          const firstRead = await reader.read();
          const firstChunk = firstRead.done ? null : firstRead.value;
          responseHeaders['Content-Type'] = detectSegmentContentType(
            firstChunk,
            upstreamCt,
            'audio/aac',
          );
          res.writeHead(upstream.status, responseHeaders);

          if (firstChunk && firstChunk.length > 0) {
            const ok = await writeChunkWithBackpressure(res, firstChunk);
            if (!ok) {
              await reader.cancel();
              return;
            }
          }

          while (!firstRead.done) {
            const { done, value } = await reader.read();
            if (done) break;
            if (value && value.length > 0) {
              const ok = await writeChunkWithBackpressure(res, value);
              if (!ok) {
                await reader.cancel();
                return;
              }
            }
          }
          if (!res.writableEnded) {
            res.end();
          }
        } catch (streamErr) {
          try {
            await reader.cancel();
          } catch {}
          if (!res.headersSent && streamErr?.name !== 'AbortError') {
            res.writeHead(
              502,
              buildApiHeaders(req, validatedCorsOrigin, {
                'Content-Type': 'text/plain; charset=utf-8',
              }),
            );
            res.end('Upstream segment stream failed');
          } else if (!res.writableEnded) {
            res.destroy();
          }
        }
        return;
      }

      res.writeHead(upstream.status, responseHeaders);
      const nodeStream = Readable.fromWeb(upstream.body);
      nodeStream.on('error', () => {
        if (!res.writableEnded) {
          res.destroy();
        }
      });
      nodeStream.pipe(res);
    } catch (err) {
      if (res.writableEnded || err?.name === 'AbortError') return;
      res.writeHead(
        502,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Upstream stream request failed');
    }
  }

  async function handleLyricsProxy(req, res, parsedUrl) {
    const method = (req.method || 'GET').toUpperCase();
    if (method === 'OPTIONS') {
      res.writeHead(
        204,
        buildApiHeaders(req, validatedCorsOrigin, { Allow: 'GET, OPTIONS' }),
      );
      res.end();
      return;
    }
    if (method !== 'GET') {
      res.writeHead(
        405,
        buildApiHeaders(req, validatedCorsOrigin, {
          Allow: 'GET, OPTIONS',
          'Content-Type': 'text/plain; charset=utf-8',
        }),
      );
      res.end('Method Not Allowed');
      return;
    }

    try {
      const target = resolveAllowedLyricsProxyTarget(parsedUrl);
      if (!target) {
        sendJson(req, res, validatedCorsOrigin, 403, {
          error: 'Lyrics upstream path is not allowed',
        });
        return;
      }

      const upstream = await fetchImpl(target.targetUrl, {
        method: 'GET',
        headers: target.headers,
        redirect: 'manual',
        signal: AbortSignal.timeout(10000),
      });
      if (upstream.status >= 300 && upstream.status < 400) {
        try {
          await upstream.body?.cancel();
        } catch {}
        sendJson(req, res, validatedCorsOrigin, 502, {
          error: 'Unexpected upstream redirect',
        });
        return;
      }

      const declaredLength = Number(upstream.headers.get('content-length') || 0);
      if (
        Number.isFinite(declaredLength) &&
        declaredLength > MAX_LYRICS_PROXY_BYTES
      ) {
        try {
          await upstream.body?.cancel();
        } catch {}
        sendJson(req, res, validatedCorsOrigin, 502, {
          error: 'Upstream response too large',
        });
        return;
      }

      const chunks = [];
      let totalBytes = 0;
      if (upstream.body) {
        const reader = upstream.body.getReader();
        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          if (!value || value.byteLength === 0) continue;
          totalBytes += value.byteLength;
          if (totalBytes > MAX_LYRICS_PROXY_BYTES) {
            try {
              await reader.cancel();
            } catch {}
            sendJson(req, res, validatedCorsOrigin, 502, {
              error: 'Upstream response too large',
            });
            return;
          }
          chunks.push(Buffer.from(value));
        }
      }
      const buf = Buffer.concat(chunks, totalBytes);

      const contentType =
        upstream.headers.get('content-type') ||
        'application/json; charset=utf-8';
      const cacheControl =
        upstream.status >= 200 && upstream.status < 300
          ? 'public, max-age=300'
          : 'no-store';
      res.writeHead(
        upstream.status,
        buildApiHeaders(req, validatedCorsOrigin, {
          'Content-Type': contentType,
          'Content-Length': String(buf.length),
          'Cache-Control': cacheControl,
        }),
      );
      res.end(buf);
    } catch {
      if (res.writableEnded) return;
      sendJson(req, res, validatedCorsOrigin, 502, {
        error: 'Upstream lyrics request failed',
      });
    }
  }

  return http.createServer(async (req, res) => {
    const method = (req.method || 'GET').toUpperCase();
    let parsedUrl;
    try {
      parsedUrl = new URL(req.url || '/', 'http://localhost');
    } catch {
      res.writeHead(400, {
        'Content-Type': 'text/plain; charset=utf-8',
        'X-Content-Type-Options': 'nosniff',
        'X-Robots-Tag': 'noindex, nofollow',
      });
      res.end('Bad Request');
      return;
    }

    if (parsedUrl.pathname.startsWith('/api/ytm-proxy/')) {
      await handleYtmProxy(req, res, parsedUrl);
      return;
    }
    if (parsedUrl.pathname.startsWith('/api/lyrics-proxy/')) {
      await handleLyricsProxy(req, res, parsedUrl);
      return;
    }
    if (parsedUrl.pathname.startsWith('/api/auth/')) {
      handleAuthApi(req, res, parsedUrl);
      return;
    }
    if (
      parsedUrl.pathname === '/api/hls-proxy' ||
      parsedUrl.pathname === '/api/hls-proxy/audio.m3u8'
    ) {
      await handleHlsProxy(req, res, parsedUrl);
      return;
    }
    if (
      parsedUrl.pathname === '/api/stream-proxy' ||
      parsedUrl.pathname === '/api/stream-proxy/seg.aac'
    ) {
      await handleStreamProxy(req, res, parsedUrl);
      return;
    }

    if (method !== 'GET' && method !== 'HEAD') {
      res.writeHead(405, {
        Allow: 'GET, HEAD',
        'Content-Type': 'text/plain; charset=utf-8',
        'X-Content-Type-Options': 'nosniff',
        'X-Robots-Tag': 'noindex, nofollow',
      });
      res.end('Method Not Allowed');
      return;
    }

    const resolved = resolveSafePath(resolvedWebRoot, parsedUrl.pathname);
    if (resolved.status !== 200) {
      res.writeHead(resolved.status, {
        'Content-Type': 'text/plain; charset=utf-8',
        'X-Content-Type-Options': 'nosniff',
        'X-Robots-Tag': 'noindex, nofollow',
      });
      res.end(resolved.status === 403 ? 'Forbidden' : 'Bad Request');
      return;
    }

    let targetPath = resolved.filePath;
    let stat;
    try {
      stat = await fsp.stat(targetPath);
      if (stat.isDirectory()) {
        targetPath = path.join(targetPath, 'index.html');
        stat = await fsp.stat(targetPath);
      }
    } catch {
      if (
        !parsedUrl.pathname.startsWith('/api/') &&
        (path.extname(parsedUrl.pathname) === '' ||
          isSpaHandlePath(parsedUrl.pathname))
      ) {
        try {
          targetPath = path.join(resolvedWebRoot, 'index.html');
          stat = await fsp.stat(targetPath);
        } catch {
          res.writeHead(404, {
            'Content-Type': 'text/plain; charset=utf-8',
            'X-Content-Type-Options': 'nosniff',
            'X-Robots-Tag': 'noindex, nofollow',
          });
          res.end('Not Found');
          return;
        }
      } else {
        res.writeHead(404, {
          'Content-Type': 'text/plain; charset=utf-8',
          'X-Content-Type-Options': 'nosniff',
          'X-Robots-Tag': 'noindex, nofollow',
        });
        res.end('Not Found');
        return;
      }
    }

    if (!stat.isFile()) {
      res.writeHead(404, {
        'Content-Type': 'text/plain; charset=utf-8',
        'X-Content-Type-Options': 'nosniff',
        'X-Robots-Tag': 'noindex, nofollow',
      });
      res.end('Not Found');
      return;
    }

    const totalSize = stat.size;
    const baseHeaders = {
      'Content-Type': getMimeType(targetPath),
      'Accept-Ranges': 'bytes',
      'Cache-Control': getCacheControl(targetPath),
      'X-Content-Type-Options': 'nosniff',
      'X-Robots-Tag': 'noindex, nofollow',
    };

    const rangeResult = parseByteRange(req.headers.range, totalSize);
    if (rangeResult?.invalid) {
      res.writeHead(416, {
        ...baseHeaders,
        'Content-Range': `bytes */${totalSize}`,
      });
      res.end();
      return;
    }

    if (rangeResult) {
      const { start, end } = rangeResult;
      const chunkLen = end - start + 1;
      res.writeHead(206, {
        ...baseHeaders,
        'Content-Range': `bytes ${start}-${end}/${totalSize}`,
        'Content-Length': String(chunkLen),
      });
      if (method === 'HEAD') {
        res.end();
        return;
      }
      const stream = fs.createReadStream(targetPath, { start, end });
      stream.on('error', () => {
        if (!res.headersSent) res.writeHead(500);
        res.end();
      });
      stream.pipe(res);
      return;
    }

    res.writeHead(200, {
      ...baseHeaders,
      'Content-Length': String(totalSize),
    });
    if (method === 'HEAD') {
      res.end();
      return;
    }
    const stream = fs.createReadStream(targetPath);
    stream.on('error', () => {
      if (!res.headersSent) res.writeHead(500);
      res.end();
    });
    stream.pipe(res);
  });
}

const isMainModule =
  process.argv[1] && path.resolve(process.argv[1]) === __filename;

if (isMainModule) {
  const webRoot = path.resolve(process.env.WEB_ROOT || DEFAULT_WEB_ROOT);
  const host = process.env.HOST || '127.0.0.1';
  const port = Number(process.env.PORT || 8765);
  const rawCors = process.env.ALLOWED_CORS_ORIGIN || '';
  const validatedCors = parseAllowedLoopbackOrigin(rawCors);
  if (rawCors.trim() && !validatedCors) {
    console.warn(
      'Ignoring invalid ALLOWED_CORS_ORIGIN (only exact http://localhost[:port] or http://127.0.0.1[:port] is allowed).',
    );
  }
  const server = createWebServer({
    webRoot,
    allowedCorsOrigin: validatedCors,
  });
  server.listen(port, host, () => {
    console.log(
      `Serving ${webRoot} on http://${host}:${port} (Accept-Ranges: bytes, serverAuth: disabled)`,
    );
  });
}
