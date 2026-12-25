import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';

import {
  ALLOWED_INNERTUBE_ENDPOINTS,
  GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES,
  clampUpstreamStreamRange,
  createWebServer,
  parseAllowedHttpsStreamUrl,
  parseAllowedLoopbackOrigin,
} from './serve_web.mjs';

async function withServer(options, fn) {
  const tmpDir = await fs.mkdtemp(path.join(os.tmpdir(), 'kotone-web-test-'));
  await fs.writeFile(
    path.join(tmpDir, 'index.html'),
    '<!DOCTYPE html><meta name="robots" content="noindex, nofollow"><title>Kotone</title>',
  );
  await fs.writeFile(path.join(tmpDir, 'robots.txt'), 'User-agent: *\nDisallow: /\n');
  await fs.writeFile(path.join(tmpDir, 'sample.bin'), '0123456789abcdef');

  const server = createWebServer({ webRoot: tmpDir, ...options });
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  try {
    await fn(baseUrl);
  } finally {
    await new Promise((resolve) => server.close(resolve));
    await fs.rm(tmpDir, { recursive: true, force: true });
  }
}

test('static files carry X-Robots-Tag noindex, nofollow and support Range 206', async () => {
  await withServer({}, async (baseUrl) => {
    const htmlRes = await fetch(`${baseUrl}/`);
    assert.equal(htmlRes.status, 200);
    assert.equal(htmlRes.headers.get('x-robots-tag'), 'noindex, nofollow');
    assert.equal(htmlRes.headers.get('x-content-type-options'), 'nosniff');
    assert.equal(htmlRes.headers.get('access-control-allow-origin'), null);

    const rangeRes = await fetch(`${baseUrl}/sample.bin`, {
      headers: { Range: 'bytes=4-9' },
    });
    assert.equal(rangeRes.status, 206);
    assert.equal(rangeRes.headers.get('content-range'), 'bytes 4-9/16');
    assert.equal(await rangeRes.text(), '456789');
  });
});

test('/api/auth/* disables server-side shared sessions and blocks writes', async () => {
  await withServer({}, async (baseUrl) => {
    const getRes = await fetch(`${baseUrl}/api/auth/session`);
    assert.equal(getRes.status, 200);
    assert.deepEqual(await getRes.json(), {
      available: false,
      signedIn: false,
    });

    for (const [method, route] of [
      ['POST', '/api/auth/session'],
      ['DELETE', '/api/auth/session'],
      ['POST', '/api/auth/pc-login'],
      ['POST', '/api/auth/pc-login/cancel'],
    ]) {
      const res = await fetch(`${baseUrl}${route}`, {
        method,
        headers: { 'Content-Type': 'application/json' },
        body: method === 'POST' ? JSON.stringify({ cookie: 'SAPISID=x' }) : undefined,
      });
      assert.equal(res.status, 403, `${method} ${route} should be 403`);
    }
  });
});

test('/api/ytm-proxy allows current 14 endpoints, rejects unknown ones, and blocks 3xx redirects', async () => {
  const seenCalls = [];
  const mockFetch = async (url, init) => {
    seenCalls.push({ url, init });
    if (url.includes('/feedback')) {
      return new Response(null, {
        status: 302,
        headers: { location: 'https://evil.example/steal' },
      });
    }
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { 'content-type': 'application/json' },
    });
  };

  assert.ok(ALLOWED_INNERTUBE_ENDPOINTS.has('subscription/subscribe'));
  assert.ok(ALLOWED_INNERTUBE_ENDPOINTS.has('subscription/unsubscribe'));
  assert.ok(ALLOWED_INNERTUBE_ENDPOINTS.has('feedback'));
  assert.ok(ALLOWED_INNERTUBE_ENDPOINTS.has('live_chat/get_live_chat'));

  await withServer({ fetchImpl: mockFetch }, async (baseUrl) => {
    const allowed = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/subscription/subscribe?prettyPrint=false`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Ytm-Auth-Cookie': 'SAPISID=visitor-a',
          'X-Ytm-Auth-Header': 'SAPISIDHASH 1_abc',
        },
        body: JSON.stringify({ channelIds: ['UC123'] }),
      },
    );
    assert.equal(allowed.status, 200);
    assert.equal(seenCalls.length, 1);
    assert.equal(seenCalls[0].init.redirect, 'manual');
    assert.equal(seenCalls[0].init.headers.Cookie, 'SAPISID=visitor-a');
    assert.equal(seenCalls[0].init.headers.Authorization, 'SAPISIDHASH 1_abc');

    // Redirect on /api/ytm-proxy must be rejected as 502 without following.
    const redirected = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/feedback`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Ytm-Auth-Cookie': 'SAPISID=visitor-a',
        },
        body: JSON.stringify({ feedbackTokens: ['t'] }),
      },
    );
    assert.equal(redirected.status, 502);
    assert.equal(seenCalls.length, 2);

    // Non-allowlisted host or endpoint is 403.
    const badHost = await fetch(
      `${baseUrl}/api/ytm-proxy/evil/youtubei/v1/browse`,
      { method: 'POST', body: '{}' },
    );
    assert.equal(badHost.status, 403);

    const badEndpoint = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/account/delete`,
      { method: 'POST', body: '{}' },
    );
    assert.equal(badEndpoint.status, 403);
  });
});

test('/api/stream-proxy passes Range 206, validates allowlist, and blocks disallowed redirects', async () => {
  const mockFetch = async (url, init) => {
    if (url.startsWith('https://rr1.googlevideo.com/redirect-evil')) {
      return new Response(null, {
        status: 302,
        headers: { location: 'http://127.0.0.1:8080/internal' },
      });
    }
    if (url.startsWith('https://rr1.googlevideo.com/redirect-ok')) {
      return new Response(null, {
        status: 302,
        headers: { location: 'https://rr2.googlevideo.com/audio' },
      });
    }
    if (url.startsWith('https://rr1.googlevideo.com/loop')) {
      return new Response(null, {
        status: 302,
        headers: { location: 'https://rr1.googlevideo.com/loop' },
      });
    }
    if (url === 'https://rr2.googlevideo.com/audio') {
      assert.equal(init.headers.Range, 'bytes=0-3');
      return new Response('ABCD', {
        status: 206,
        headers: {
          'content-type': 'audio/mp4',
          'accept-ranges': 'bytes',
          'content-range': 'bytes 0-3/100',
          'content-length': '4',
        },
      });
    }
    return new Response('unexpected', { status: 500 });
  };

  await withServer({ fetchImpl: mockFetch }, async (baseUrl) => {
    // Disallowed host rejected with 403.
    const forbidden = await fetch(
      `${baseUrl}/api/stream-proxy?url=${encodeURIComponent('https://example.com/a.mp4')}`,
    );
    assert.equal(forbidden.status, 403);

    // Disallowed redirect target rejected with 403.
    const evilRedirect = await fetch(
      `${baseUrl}/api/stream-proxy?url=${encodeURIComponent('https://rr1.googlevideo.com/redirect-evil')}`,
    );
    assert.equal(evilRedirect.status, 403);

    // Excessive redirects rejected with 502.
    const loopRedirect = await fetch(
      `${baseUrl}/api/stream-proxy?url=${encodeURIComponent('https://rr1.googlevideo.com/loop')}`,
    );
    assert.equal(loopRedirect.status, 502);

    // Valid allowlisted redirect preserves Range and 206.
    const okRange = await fetch(
      `${baseUrl}/api/stream-proxy?url=${encodeURIComponent('https://rr1.googlevideo.com/redirect-ok')}`,
      { headers: { Range: 'bytes=0-3' } },
    );
    assert.equal(okRange.status, 206);
    assert.equal(okRange.headers.get('content-range'), 'bytes 0-3/100');
    assert.equal(await okRange.text(), 'ABCD');
  });
});

test('/api/hls-proxy rewrites audio playlist and blocks disallowed hosts/redirects', async () => {
  const mockFetch = async (url) => {
    if (url === 'https://manifest.googlevideo.com/master.m3u8') {
      return new Response(
        '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="234",URI="https://manifest.googlevideo.com/audio.m3u8"\n',
        { status: 200 },
      );
    }
    if (url === 'https://manifest.googlevideo.com/audio.m3u8') {
      return new Response(
        '#EXTM3U\n#EXTINF:5.0,\nhttps://rr1.googlevideo.com/seg1.ts\n',
        { status: 200 },
      );
    }
    if (url === 'https://manifest.googlevideo.com/redirect-evil') {
      return new Response(null, {
        status: 302,
        headers: { location: 'https://evil.example/audio.m3u8' },
      });
    }
    return new Response('not found', { status: 404 });
  };

  await withServer({ fetchImpl: mockFetch }, async (baseUrl) => {
    const okRes = await fetch(
      `${baseUrl}/api/hls-proxy/audio.m3u8?url=${encodeURIComponent('https://manifest.googlevideo.com/master.m3u8')}`,
    );
    assert.equal(okRes.status, 200);
    const body = await okRes.text();
    assert.match(body, /\/api\/stream-proxy\/seg\.aac\?url=https%3A%2F%2Frr1\.googlevideo\.com%2Fseg1\.ts/);

    const badHost = await fetch(
      `${baseUrl}/api/hls-proxy/audio.m3u8?url=${encodeURIComponent('https://evil.example/master.m3u8')}`,
    );
    assert.equal(badHost.status, 403);

    const badRedirect = await fetch(
      `${baseUrl}/api/hls-proxy/audio.m3u8?url=${encodeURIComponent('https://manifest.googlevideo.com/redirect-evil')}`,
    );
    assert.equal(badRedirect.status, 403);
  });
});

test('CORS rejects wildcard and non-loopback origins and matches exact loopback origin', async () => {
  assert.equal(parseAllowedLoopbackOrigin('*'), null);
  assert.equal(parseAllowedLoopbackOrigin('https://music.hisameria.com'), null);
  assert.equal(parseAllowedLoopbackOrigin('http://localhost:8080/path'), null);
  assert.equal(
    parseAllowedLoopbackOrigin('http://localhost:8080'),
    'http://localhost:8080',
  );
  assert.equal(
    parseAllowedLoopbackOrigin('http://127.0.0.1:8765'),
    'http://127.0.0.1:8765',
  );

  // Wildcard misconfiguration must never emit Access-Control-Allow-Origin.
  await withServer({ allowedCorsOrigin: '*' }, async (baseUrl) => {
    const res = await fetch(`${baseUrl}/api/auth/session`, {
      headers: { Origin: 'https://evil.example' },
    });
    assert.equal(res.headers.get('access-control-allow-origin'), null);
  });

  // Valid loopback origin emits ACAO only on exact match.
  await withServer(
    { allowedCorsOrigin: 'http://localhost:8080' },
    async (baseUrl) => {
      const matched = await fetch(`${baseUrl}/api/auth/session`, {
        headers: { Origin: 'http://localhost:8080' },
      });
      assert.equal(
        matched.headers.get('access-control-allow-origin'),
        'http://localhost:8080',
      );
      assert.match(matched.headers.get('vary') || '', /Origin/);

      const mismatched = await fetch(`${baseUrl}/api/auth/session`, {
        headers: { Origin: 'http://localhost:9999' },
      });
      assert.equal(mismatched.headers.get('access-control-allow-origin'), null);
    },
  );
});

test('parseAllowedHttpsStreamUrl rejects non-HTTPS, credentials, and unknown hosts', () => {
  assert.equal(parseAllowedHttpsStreamUrl('http://rr1.googlevideo.com/a').forbidden, true);
  assert.equal(parseAllowedHttpsStreamUrl('https://user:pass@rr1.googlevideo.com/a').forbidden, true);
  assert.equal(parseAllowedHttpsStreamUrl('https://evilgooglevideo.com/a').forbidden, true);
  assert.equal(parseAllowedHttpsStreamUrl('https://rr1.googlevideo.com/a').forbidden, false);
});

test('clampUpstreamStreamRange bounds open and oversized googlevideo /videoplayback ranges', () => {
  const gvUrl = new URL(
    'https://rr1---sn-test.googlevideo.com/videoplayback?clen=5505474&itag=140',
  );
  assert.equal(
    clampUpstreamStreamRange('bytes=0-', gvUrl),
    `bytes=0-${GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES - 1}`,
  );
  // Clamps to clen - 1 near end of stream.
  assert.equal(
    clampUpstreamStreamRange('bytes=5000000-', gvUrl),
    'bytes=5000000-5505473',
  );
  // Clamps oversized closed ranges (e.g. >1 MiB full-file requests).
  assert.equal(
    clampUpstreamStreamRange('bytes=0-5505473', gvUrl),
    `bytes=0-${GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES - 1}`,
  );
  // Preserves small probes (e.g. iOS Safari bytes=0-1).
  assert.equal(clampUpstreamStreamRange('bytes=0-1', gvUrl), 'bytes=0-1');
  // Preserves suffix ranges and out-of-bounds starts for upstream handling.
  assert.equal(clampUpstreamStreamRange('bytes=-512', gvUrl), 'bytes=-512');
  assert.equal(
    clampUpstreamStreamRange('bytes=9999999-', gvUrl),
    `bytes=9999999-${9999999 + GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES - 1}`,
  );
  // Does not clamp HLS segment routes or non-googlevideo media hosts.
  assert.equal(
    clampUpstreamStreamRange('bytes=0-', gvUrl, { isSegmentRoute: true }),
    'bytes=0-',
  );
  assert.equal(
    clampUpstreamStreamRange(
      'bytes=0-',
      new URL('https://i.ytimg.com/vi/abc/hqdefault.jpg'),
    ),
    'bytes=0-',
  );
});

test('/api/stream-proxy clamps open-ended Range on googlevideo /videoplayback requests', async () => {
  const seenRanges = [];
  const mockFetch = async (url, init) => {
    seenRanges.push(init.headers.Range);
    return new Response('AUDIO', {
      status: 206,
      headers: {
        'content-type': 'audio/mp4',
        'accept-ranges': 'bytes',
        'content-range': 'bytes 0-1048575/5505474',
        'content-length': '5',
      },
    });
  };

  await withServer({ fetchImpl: mockFetch }, async (baseUrl) => {
    const target =
      'https://rr4---sn-test.googlevideo.com/videoplayback?clen=5505474&itag=140';
    const res = await fetch(
      `${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`,
      { headers: { Range: 'bytes=0-' } },
    );
    assert.equal(res.status, 206);
    assert.deepEqual(seenRanges, ['bytes=0-1048575']);
    assert.equal(await res.text(), 'AUDIO');
  });
});
