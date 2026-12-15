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
import { createServerAuthManager } from './server_auth.mjs';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const REPO_ROOT = path.resolve(__dirname, '..');
const DEFAULT_WEB_ROOT = path.resolve(REPO_ROOT, 'build', 'web');
const authManager = createServerAuthManager({ rootDir: REPO_ROOT });

const webRoot = path.resolve(process.env.WEB_ROOT || DEFAULT_WEB_ROOT);
const host = process.env.HOST || '127.0.0.1';
const port = Number(process.env.PORT || 8765);
const disableServerAuth =
  process.env.DISABLE_SERVER_AUTH === '1' ||
  process.env.DISABLE_SERVER_AUTH === 'true';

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

const NO_CACHE_BASENAMES = new Set([
  'index.html',
  'manifest.json',
  'flutter_bootstrap.js',
  'flutter_service_worker.js',
  'version.json',
]);

const NO_CACHE_EXTENSIONS = new Set([
  '.html',
  '.json',
  '.js',
  '.mjs',
  '.wasm',
  '.frag',
  '.css',
]);

function getMimeType(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  return MIME_TYPES[ext] || 'application/octet-stream';
}

function getCacheControl(filePath) {
  const ext = path.extname(filePath).toLowerCase();
  const base = path.basename(filePath).toLowerCase();
  if (NO_CACHE_EXTENSIONS.has(ext) || NO_CACHE_BASENAMES.has(base)) {
    return 'no-store, no-cache, must-revalidate';
  }
  return 'public, max-age=3600';
}

function resolveSafePath(pathname) {
  let decoded;
  try {
    decoded = decodeURIComponent(pathname);
  } catch {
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

const YTM_PROXY_HOSTS = {
  music: 'https://music.youtube.com',
  www: 'https://www.youtube.com',
};

const ALLOWED_INNERTUBE_ENDPOINTS = new Set([
  'browse',
  'search',
  'next',
  'player',
  'account/account_menu',
  'like/like',
  'like/removelike',
  // プレイリストの作成・編集（ログイン時のみ）
  'playlist/get_add_to_playlist',
  'playlist/create',
  'browse/edit_playlist',
  'playlist/delete',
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

function isAllowedStreamHostname(hostname) {
  const lower = hostname.toLowerCase();
  return ALLOWED_STREAM_HOST_SUFFIXES.some(
    (suffix) => lower === suffix || lower.endsWith('.' + suffix),
  );
}

function parseAllowedHttpsStreamUrl(rawUrl) {
  let targetUrl;
  try {
    targetUrl = new URL(rawUrl);
  } catch {
    return null;
  }
  if (
    targetUrl.protocol !== 'https:' ||
    !targetUrl.hostname ||
    !isAllowedStreamHostname(targetUrl.hostname)
  ) {
    return { forbidden: true, url: targetUrl };
  }
  return { forbidden: false, url: targetUrl };
}

function writeApiCorsHeaders(extra = {}) {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, HEAD, POST, DELETE, OPTIONS',
    'Access-Control-Allow-Headers':
      'Content-Type, Range, X-YouTube-Client-Name, X-YouTube-Client-Version, X-Goog-Visitor-Id, X-Ytm-Target-Ua, X-Ytm-Auth-Cookie, X-Ytm-Auth-Header, X-Origin, X-Goog-AuthUser',
    'Access-Control-Expose-Headers':
      'Content-Length, Content-Range, Accept-Ranges, Content-Type',
    'Cache-Control': 'no-store, no-cache, must-revalidate',
    ...extra,
  };
}

function sendJson(res, statusCode, payload) {
  const body = Buffer.from(JSON.stringify(payload), 'utf8');
  res.writeHead(
    statusCode,
    writeApiCorsHeaders({
      'Content-Type': 'application/json; charset=utf-8',
      'Content-Length': String(body.length),
    }),
  );
  res.end(body);
}

async function handleAuthApi(req, res, parsedUrl) {
  const method = (req.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    res.writeHead(204, writeApiCorsHeaders());
    res.end();
    return;
  }

  if (disableServerAuth) {
    if (parsedUrl.pathname === '/api/auth/session' && method === 'GET') {
      sendJson(res, 200, { available: false, signedIn: false });
      return;
    }
    sendJson(res, 403, {
      available: false,
      signedIn: false,
      error: 'Server-side auth is disabled',
    });
    return;
  }

  if (parsedUrl.pathname === '/api/auth/session') {
    if (method === 'GET') {
      sendJson(res, 200, await authManager.getSessionStatus());
      return;
    }
    if (method === 'DELETE') {
      sendJson(res, 200, await authManager.clearSession());
      return;
    }
    if (method === 'POST') {
      let body;
      try {
        body = await readRequestBody(req);
      } catch (err) {
        sendJson(res, err?.message === 'PAYLOAD_TOO_LARGE' ? 413 : 400, {
          error: 'リクエストボディが不正です',
        });
        return;
      }
      let parsedBody = {};
      try {
        parsedBody = body.length > 0 ? JSON.parse(body.toString('utf8')) : {};
      } catch {
        sendJson(res, 400, { error: 'JSON 形式が不正です' });
        return;
      }
      const result = await authManager.saveManualCookie(parsedBody?.cookie);
      if (!result.ok) {
        sendJson(res, 400, { error: result.error });
        return;
      }
      sendJson(res, 200, result.status);
      return;
    }
    res.writeHead(
      405,
      writeApiCorsHeaders({ Allow: 'GET, POST, DELETE, OPTIONS' }),
    );
    res.end('Method Not Allowed');
    return;
  }

  if (parsedUrl.pathname === '/api/auth/pc-login') {
    if (method !== 'POST') {
      res.writeHead(405, writeApiCorsHeaders({ Allow: 'POST, OPTIONS' }));
      res.end('Method Not Allowed');
      return;
    }
    const result = await authManager.startPcBrowserLogin();
    sendJson(
      res,
      result.ok ? 200 : 500,
      result.ok
        ? result.status
        : { ...result.status, error: result.error },
    );
    return;
  }

  if (parsedUrl.pathname === '/api/auth/pc-login/cancel') {
    if (method !== 'POST') {
      res.writeHead(405, writeApiCorsHeaders({ Allow: 'POST, OPTIONS' }));
      res.end('Method Not Allowed');
      return;
    }
    sendJson(res, 200, await authManager.cancelPcBrowserLogin());
    return;
  }

  sendJson(res, 404, { error: 'Not Found' });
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

async function handleYtmProxy(req, res, parsedUrl) {
  const method = (req.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    res.writeHead(204, writeApiCorsHeaders());
    res.end();
    return;
  }
  if (method !== 'POST') {
    res.writeHead(
      405,
      writeApiCorsHeaders({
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
      404,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Not Found');
    return;
  }

  const [, hostAlias, endpoint] = match;
  if (!ALLOWED_INNERTUBE_ENDPOINTS.has(endpoint)) {
    res.writeHead(
      404,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Not Found');
    return;
  }

  const targetOrigin = YTM_PROXY_HOSTS[hostAlias];
  const upstreamUrl = new URL(`/youtubei/v1/${endpoint}`, targetOrigin);
  upstreamUrl.search = parsedUrl.search || '?prettyPrint=false';
  if (!upstreamUrl.searchParams.has('prettyPrint')) {
    upstreamUrl.searchParams.set('prettyPrint', 'false');
  }

  let body;
  try {
    body = await readRequestBody(req);
  } catch (err) {
    const status = err?.message === 'PAYLOAD_TOO_LARGE' ? 413 : 400;
    res.writeHead(
      status,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end(status === 413 ? 'Payload Too Large' : 'Bad Request');
    return;
  }

  const headers = {
    'Content-Type': 'application/json',
    'User-Agent': req.headers['x-ytm-target-ua'] || DEFAULT_WEB_UA,
    Origin: targetOrigin,
    Referer: `${targetOrigin}/`,
    'Accept-Language': 'ja-JP,ja;q=0.9,en-US;q=0.8,en;q=0.7',
  };

  for (const h of [
    'x-youtube-client-name',
    'x-youtube-client-version',
    'x-goog-visitor-id',
    'x-origin',
    'x-goog-authuser',
  ]) {
    if (typeof req.headers[h] === 'string' && req.headers[h].length > 0) {
      headers[h] = req.headers[h];
    }
  }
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
  } else if (hostAlias === 'music' && !disableServerAuth) {
    const serverHeaders = await authManager.getInjectionHeaders(targetOrigin);
    if (serverHeaders) {
      headers.Cookie = serverHeaders.Cookie;
      headers.Authorization = serverHeaders.Authorization;
      headers['x-origin'] = serverHeaders['x-origin'];
      headers['x-goog-authuser'] = serverHeaders['x-goog-authuser'];
    }
  }

  const controller = new AbortController();
  res.on('close', () => controller.abort());

  try {
    const upstream = await fetch(upstreamUrl.toString(), {
      method: 'POST',
      headers,
      body,
      signal: controller.signal,
    });
    const payload = Buffer.from(await upstream.arrayBuffer());
    res.writeHead(
      upstream.status,
      writeApiCorsHeaders({
        'Content-Type':
          upstream.headers.get('content-type') || 'application/json; charset=utf-8',
        'Content-Length': String(payload.length),
      }),
    );
    res.end(payload);
  } catch (err) {
    if (res.writableEnded) return;
    res.writeHead(
      502,
      writeApiCorsHeaders({ 'Content-Type': 'application/json; charset=utf-8' }),
    );
    res.end(
      JSON.stringify({
        error: 'Upstream InnerTube request failed',
        detail: String(err?.message || err),
      }),
    );
  }
}

async function writeChunkWithBackpressure(res, chunk) {
  if (res.writableEnded || res.destroyed) {
    return false;
  }
  const canContinue = res.write(Buffer.from(chunk));
  if (canContinue) {
    return true;
  }
  await new Promise((resolve) => {
    const cleanup = () => {
      res.removeListener('drain', cleanup);
      res.removeListener('close', cleanup);
      res.removeListener('error', cleanup);
      resolve();
    };
    res.once('drain', cleanup);
    res.once('close', cleanup);
    res.once('error', cleanup);
  });
  return !res.writableEnded && !res.destroyed;
}

async function handleHlsProxy(req, res, parsedUrl) {
  const method = (req.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    res.writeHead(204, writeApiCorsHeaders());
    res.end();
    return;
  }
  if (method !== 'GET' && method !== 'HEAD') {
    res.writeHead(
      405,
      writeApiCorsHeaders({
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
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Missing url query parameter');
    return;
  }

  const parsedTarget = parseAllowedHttpsStreamUrl(targetRaw);
  if (!parsedTarget) {
    res.writeHead(
      400,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Invalid url query parameter');
    return;
  }
  if (parsedTarget.forbidden) {
    res.writeHead(
      403,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Forbidden stream host');
    return;
  }

  const controller = new AbortController();
  const abortUpstream = () => {
    if (!res.writableEnded) {
      controller.abort();
    }
  };
  res.on('close', abortUpstream);

  const upstreamHeaders = {
    'User-Agent': req.headers['x-ytm-target-ua'] || DEFAULT_STREAM_UA,
    Accept: '*/*',
  };

  try {
    const masterResp = await fetch(parsedTarget.url.toString(), {
      method: 'GET',
      headers: upstreamHeaders,
      redirect: 'follow',
      signal: controller.signal,
    });
    if (!masterResp.ok) {
      res.writeHead(
        masterResp.status,
        writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
      );
      res.end('Upstream HLS master fetch failed');
      return;
    }

    const masterText = await masterResp.text();
    let mediaBaseUrl = parsedTarget.url.toString();
    let mediaText = masterText;

    const audioPlaylistUrl = selectBestAudioPlaylistUrl(masterText, mediaBaseUrl);
    if (audioPlaylistUrl) {
      const parsedAudio = parseAllowedHttpsStreamUrl(audioPlaylistUrl);
      if (!parsedAudio || parsedAudio.forbidden) {
        res.writeHead(
          403,
          writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
        );
        res.end('Forbidden HLS playlist host');
        return;
      }
      const mediaResp = await fetch(parsedAudio.url.toString(), {
        method: 'GET',
        headers: upstreamHeaders,
        redirect: 'follow',
        signal: controller.signal,
      });
      if (!mediaResp.ok) {
        res.writeHead(
          mediaResp.status,
          writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
        );
        res.end('Upstream HLS audio playlist fetch failed');
        return;
      }
      mediaBaseUrl = parsedAudio.url.toString();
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
      writeApiCorsHeaders({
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
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Upstream HLS request failed');
  }
}

async function handleStreamProxy(req, res, parsedUrl) {
  const method = (req.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    res.writeHead(204, writeApiCorsHeaders());
    res.end();
    return;
  }
  if (method !== 'GET' && method !== 'HEAD') {
    res.writeHead(
      405,
      writeApiCorsHeaders({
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
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Missing url query parameter');
    return;
  }

  const parsedTarget = parseAllowedHttpsStreamUrl(targetRaw);
  if (!parsedTarget) {
    res.writeHead(
      400,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Invalid url query parameter');
    return;
  }
  if (parsedTarget.forbidden) {
    res.writeHead(
      403,
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Forbidden stream host');
    return;
  }

  const targetUrl = parsedTarget.url;
  const isSegmentRoute = parsedUrl.pathname === '/api/stream-proxy/seg.aac';

  const upstreamHeaders = {
    'User-Agent': req.headers['x-ytm-target-ua'] || DEFAULT_STREAM_UA,
    Accept: '*/*',
  };
  if (typeof req.headers.range === 'string' && req.headers.range.length > 0) {
    upstreamHeaders.Range = req.headers.range;
  }

  const controller = new AbortController();
  const abortUpstream = () => {
    if (!res.writableEnded) {
      controller.abort();
    }
  };
  res.on('close', abortUpstream);

  try {
    const upstream = await fetch(targetUrl.toString(), {
      method,
      headers: upstreamHeaders,
      redirect: 'follow',
      signal: controller.signal,
    });

    const targetHostLower = targetUrl.hostname.toLowerCase();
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
    const cleanedUpstreamCt = (upstreamCt || '').split(';')[0].trim().toLowerCase();
    const needsSegmentSniff =
      isSegmentRoute && (!cleanedUpstreamCt || cleanedUpstreamCt === 'application/octet-stream');

    const responseHeaders = writeApiCorsHeaders({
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
            writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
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
      writeApiCorsHeaders({ 'Content-Type': 'text/plain; charset=utf-8' }),
    );
    res.end('Upstream stream request failed');
  }
}

const MAX_LYRICS_PROXY_BYTES = 2 * 1024 * 1024;

async function handleLyricsProxy(req, res, parsedUrl) {
  const method = (req.method || 'GET').toUpperCase();
  if (method === 'OPTIONS') {
    res.writeHead(204, writeApiCorsHeaders({ Allow: 'GET, OPTIONS' }));
    res.end();
    return;
  }
  if (method !== 'GET') {
    res.writeHead(
      405,
      writeApiCorsHeaders({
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
      res.writeHead(
        403,
        writeApiCorsHeaders({ 'Content-Type': 'application/json; charset=utf-8' }),
      );
      res.end(JSON.stringify({ error: 'Lyrics upstream path is not allowed' }));
      return;
    }

    const upstream = await fetch(target.targetUrl, {
      method: 'GET',
      headers: target.headers,
      redirect: 'manual',
      signal: AbortSignal.timeout(10000),
    });
    if (upstream.status >= 300 && upstream.status < 400) {
      try {
        await upstream.body?.cancel();
      } catch {}
      res.writeHead(
        502,
        writeApiCorsHeaders({ 'Content-Type': 'application/json; charset=utf-8' }),
      );
      res.end(JSON.stringify({ error: 'Unexpected upstream redirect' }));
      return;
    }

    const declaredLength = Number(upstream.headers.get('content-length') || 0);
    if (Number.isFinite(declaredLength) && declaredLength > MAX_LYRICS_PROXY_BYTES) {
      try {
        await upstream.body?.cancel();
      } catch {}
      res.writeHead(
        502,
        writeApiCorsHeaders({ 'Content-Type': 'application/json; charset=utf-8' }),
      );
      res.end(JSON.stringify({ error: 'Upstream response too large' }));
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
          res.writeHead(
            502,
            writeApiCorsHeaders({ 'Content-Type': 'application/json; charset=utf-8' }),
          );
          res.end(JSON.stringify({ error: 'Upstream response too large' }));
          return;
        }
        chunks.push(Buffer.from(value));
      }
    }
    const buf = Buffer.concat(chunks, totalBytes);

    const contentType =
      upstream.headers.get('content-type') || 'application/json; charset=utf-8';
    const cacheControl =
      upstream.status >= 200 && upstream.status < 300
        ? 'public, max-age=300'
        : 'no-store';
    res.writeHead(
      upstream.status,
      writeApiCorsHeaders({
        'Content-Type': contentType,
        'Content-Length': buf.length,
        'Cache-Control': cacheControl,
      }),
    );
    res.end(buf);
  } catch (err) {
    if (res.writableEnded) return;
    res.writeHead(
      502,
      writeApiCorsHeaders({ 'Content-Type': 'application/json; charset=utf-8' }),
    );
    res.end(JSON.stringify({ error: 'Upstream lyrics request failed' }));
  }
}

const server = http.createServer(async (req, res) => {
  const method = (req.method || 'GET').toUpperCase();
  const parsedUrl = new URL(req.url || '/', `http://${host}`);

  if (parsedUrl.pathname.startsWith('/api/ytm-proxy/')) {
    await handleYtmProxy(req, res, parsedUrl);
    return;
  }
  if (parsedUrl.pathname.startsWith('/api/lyrics-proxy/')) {
    await handleLyricsProxy(req, res, parsedUrl);
    return;
  }
  if (parsedUrl.pathname.startsWith('/api/auth/')) {
    await handleAuthApi(req, res, parsedUrl);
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
    });
    res.end('Method Not Allowed');
    return;
  }

  const resolved = resolveSafePath(parsedUrl.pathname);
  if (resolved.status !== 200) {
    res.writeHead(resolved.status, { 'Content-Type': 'text/plain; charset=utf-8' });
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
      path.extname(parsedUrl.pathname) === ''
    ) {
      try {
        targetPath = path.join(webRoot, 'index.html');
        stat = await fsp.stat(targetPath);
      } catch {
        res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
        res.end('Not Found');
        return;
      }
    } else {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('Not Found');
      return;
    }
  }

  if (!stat.isFile()) {
    res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('Not Found');
    return;
  }

  const totalSize = stat.size;
  const baseHeaders = {
    'Content-Type': getMimeType(targetPath),
    'Accept-Ranges': 'bytes',
    'Cache-Control': getCacheControl(targetPath),
    'X-Content-Type-Options': 'nosniff',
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

server.listen(port, host, () => {
  console.log(
    `Serving ${webRoot} on http://${host}:${port} (Accept-Ranges: bytes, serverAuth: ${disableServerAuth ? 'disabled' : 'enabled'})`,
  );
});
