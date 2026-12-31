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
  isSpaHandlePath,
  normalizeAllowedResolveUrl,
  parseAllowedHttpsStreamUrl,
  parseAllowedLoopbackOrigin,
  resolveUpstreamStreamRange,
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
    assert.equal(
      htmlRes.headers.get('cache-control'),
      'no-store, no-cache, must-revalidate',
    );
    assert.equal(htmlRes.headers.get('x-content-type-options'), 'nosniff');
    assert.equal(htmlRes.headers.get('access-control-allow-origin'), null);

    const rangeRes = await fetch(`${baseUrl}/sample.bin`, {
      headers: { Range: 'bytes=4-9' },
    });
    assert.equal(rangeRes.status, 206);
    // Non-hashed assets must not be cached either: a cached copy from the
    // previous deployment would mix with the new bundle.
    assert.equal(
      rangeRes.headers.get('cache-control'),
      'no-store, no-cache, must-revalidate',
    );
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

test('/api/ytm-proxy allows only 6 unauthenticated endpoints, strips auth headers, and blocks 3xx redirects', async () => {
  const seenCalls = [];
  const mockFetch = async (url, init) => {
    seenCalls.push({ url, init });
    if (url.includes('/search')) {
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

  assert.deepEqual([...ALLOWED_INNERTUBE_ENDPOINTS].sort(), [
    'browse',
    'live_chat/get_live_chat',
    'navigation/resolve_url',
    'next',
    'player',
    'search',
  ]);

  const removedAccountEndpoints = [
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
  ];

  await withServer({ fetchImpl: mockFetch }, async (baseUrl) => {
    // Allowed endpoint succeeds, never forwards visitor auth headers.
    const allowed = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/browse?prettyPrint=false`,
      {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'X-Ytm-Auth-Cookie': 'SAPISID=visitor-a',
          'X-Ytm-Auth-Header': 'SAPISIDHASH 1_abc',
          'X-Goog-AuthUser': '0',
        },
        body: JSON.stringify({ browseId: 'FEmusic_home' }),
      },
    );
    assert.equal(allowed.status, 200);
    assert.equal(seenCalls.length, 1);
    assert.equal(seenCalls[0].init.redirect, 'manual');
    assert.equal(seenCalls[0].init.headers.Cookie, undefined);
    assert.equal(seenCalls[0].init.headers.Authorization, undefined);
    assert.equal(seenCalls[0].init.headers['x-goog-authuser'], undefined);

    // Redirect on /api/ytm-proxy must be rejected as 502 without following.
    const redirected = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/search?prettyPrint=false`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ query: 'test' }),
      },
    );
    assert.equal(redirected.status, 502);
    assert.equal(seenCalls.length, 2);

    // All removed account endpoints must be rejected with 403 without hitting upstream.
    for (const endpoint of removedAccountEndpoints) {
      const blocked = await fetch(
        `${baseUrl}/api/ytm-proxy/music/youtubei/v1/${endpoint}?prettyPrint=false`,
        {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'X-Ytm-Auth-Cookie': 'SAPISID=visitor-a',
          },
          body: '{}',
        },
      );
      assert.equal(blocked.status, 403, `${endpoint} should be 403`);
    }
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
  // Preserves small suffix ranges; oversized suffixes clamp to the last
  // 1 MiB, and out-of-bounds starts are unsatisfiable (416 upstream).
  assert.equal(clampUpstreamStreamRange('bytes=-512', gvUrl), 'bytes=-512');
  assert.equal(
    clampUpstreamStreamRange('bytes=-2097152', gvUrl),
    `bytes=${5505474 - GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES}-5505473`,
  );
  assert.equal(clampUpstreamStreamRange('bytes=9999999-', gvUrl), null);
  assert.deepEqual(resolveUpstreamStreamRange('bytes=5505474-', gvUrl), {
    kind: 'unsatisfiable',
    clen: 5505474,
  });
  // Missing Range on GET synthesizes the first chunk; HEAD passes through.
  assert.equal(
    clampUpstreamStreamRange(null, gvUrl),
    `bytes=0-${GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES - 1}`,
  );
  assert.equal(
    clampUpstreamStreamRange(null, gvUrl, { method: 'HEAD' }),
    null,
  );
  // Closed range overshooting clen clamps to clen - 1.
  assert.equal(
    clampUpstreamStreamRange('bytes=5505400-5505500', gvUrl),
    'bytes=5505400-5505473',
  );
  // Malformed and unsafe ranges pass through unchanged.
  assert.equal(clampUpstreamStreamRange('bytes=-0', gvUrl), 'bytes=-0');
  assert.equal(
    clampUpstreamStreamRange('bytes=0-1,4-5', gvUrl),
    'bytes=0-1,4-5',
  );
  assert.equal(
    clampUpstreamStreamRange('bytes=99999999999999999999-', gvUrl),
    'bytes=99999999999999999999-',
  );
  // Invalid clen is ignored instead of synthesizing a broken range.
  const badClen = new URL(
    'https://rr1---sn-test.googlevideo.com/videoplayback?clen=0&itag=140',
  );
  assert.equal(
    clampUpstreamStreamRange(null, badClen),
    `bytes=0-${GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES - 1}`,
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

test('/api/stream-proxy synthesizes a bounded Range, answers 416 locally, and logs one masked line', async () => {
  const seenRanges = [];
  const logs = [];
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
  await withServer(
    { fetchImpl: mockFetch, logStreamProxy: (line) => logs.push(line) },
    async (baseUrl) => {
      const target =
        'https://rr4---sn-test.googlevideo.com/videoplayback?clen=5505474&itag=140&sig=secret-value';
      const res = await fetch(
        `${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`,
      );
      assert.equal(res.status, 206);
      assert.equal(await res.text(), 'AUDIO');
      assert.deepEqual(seenRanges, ['bytes=0-1048575']);

      const unsatisfiable = await fetch(
        `${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`,
        { headers: { Range: 'bytes=5505474-' } },
      );
      assert.equal(unsatisfiable.status, 416);
      assert.equal(
        unsatisfiable.headers.get('content-range'),
        'bytes */5505474',
      );
      assert.equal(unsatisfiable.headers.get('accept-ranges'), 'bytes');
      assert.equal(await unsatisfiable.text(), '');
      // The 416 is answered locally without another upstream fetch.
      assert.deepEqual(seenRanges, ['bytes=0-1048575']);

      const missing = await fetch(`${baseUrl}/api/stream-proxy`);
      assert.equal(missing.status, 400);
      await missing.text();

      const options = await fetch(`${baseUrl}/api/stream-proxy`, {
        method: 'OPTIONS',
      });
      assert.equal(options.status, 204);
      await options.text();

      await new Promise((resolve) => setTimeout(resolve, 50));
      assert.equal(logs.length, 4);
      for (const line of logs) {
        assert.ok(!line.includes('secret-value'), line);
        assert.ok(!line.includes('googlevideo'), line);
        assert.match(line, /^\[stream-proxy\] route=stream-proxy /);
      }
      assert.match(logs[0], /range=- status=206/);
      assert.match(logs[1], /range=bytes=5505474- status=416/);
      assert.match(logs[2], /status=400/);
      assert.match(logs[3], /method=OPTIONS .* status=204/);
    },
  );
});

test('resolveUpstreamStreamRange boundary cases', () => {
  const noClen = new URL(
    'https://rr1---sn-test.googlevideo.com/videoplayback?itag=140',
  );
  // Oversized suffix without clen clamps to a 1 MiB suffix.
  assert.equal(
    clampUpstreamStreamRange('bytes=-2097152', noClen),
    `bytes=-${GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES}`,
  );
  // Suffix larger than a small clen resolves to the whole file.
  const small = new URL(
    'https://rr1---sn-test.googlevideo.com/videoplayback?clen=1000&itag=140',
  );
  assert.equal(clampUpstreamStreamRange('bytes=-2097152', small), 'bytes=0-999');
  assert.equal(clampUpstreamStreamRange(null, small), 'bytes=0-999');
  // Invalid clen values are ignored.
  for (const bad of ['abc', '99999999999999999999', '-5']) {
    const url = new URL(
      `https://rr1---sn-test.googlevideo.com/videoplayback?clen=${bad}&itag=140`,
    );
    assert.equal(
      clampUpstreamStreamRange(null, url),
      `bytes=0-${GOOGLEVIDEO_MAX_RANGE_CHUNK_BYTES - 1}`,
    );
  }
  // End before start passes through; bounded start at clen is 416.
  const gvUrl = new URL(
    'https://rr1---sn-test.googlevideo.com/videoplayback?clen=5505474&itag=140',
  );
  assert.equal(clampUpstreamStreamRange('bytes=100-50', gvUrl), 'bytes=100-50');
  assert.deepEqual(resolveUpstreamStreamRange('bytes=5505474-5505500', gvUrl), {
    kind: 'unsatisfiable',
    clen: 5505474,
  });
});

test('/api/stream-proxy logs exactly one masked line on every path', async () => {
  const logs = [];
  let mode = 'ok';
  const mockFetch = async (url, init) => {
    if (mode === 'throw') throw new Error('upstream down');
    if (mode === 'forbidden') {
      return new Response('', { status: 403 });
    }
    return new Response('SEG', {
      status: 200,
      headers: { 'content-type': 'audio/aac', 'content-length': '3' },
    });
  };
  await withServer(
    { fetchImpl: mockFetch, logStreamProxy: (line) => logs.push(line) },
    async (baseUrl) => {
      const target =
        'https://rr4---sn-test.googlevideo.com/videoplayback?clen=100&sig=dummy';
      const segTarget =
        'https://rr4---sn-test.googlevideo.com/videoplayback?sq=1&sig=dummy';
      const cases = [
        // Forbidden host (local 403).
        [`${baseUrl}/api/stream-proxy?url=${encodeURIComponent('https://evil.example.com/x?sig=dummy')}`, {}],
        // Method not allowed.
        [`${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`, { method: 'POST' }],
        // Upstream status passthrough.
        [`${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`, { headers: { Range: 'bytes=0-3' } }],
        // HEAD.
        [`${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`, { method: 'HEAD' }],
        // Segment route.
        [`${baseUrl}/api/stream-proxy/seg.aac?url=${encodeURIComponent(segTarget)}`, {}],
      ];
      mode = 'forbidden';
      for (const [url, init] of cases.slice(0, 3)) {
        const res = await fetch(url, init);
        await res.text();
      }
      mode = 'ok';
      for (const [url, init] of cases.slice(3)) {
        const res = await fetch(url, init);
        await res.text();
      }
      mode = 'throw';
      const failed = await fetch(
        `${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`,
      );
      assert.equal(failed.status, 502);
      await failed.text();

      await new Promise((resolve) => setTimeout(resolve, 50));
      assert.equal(logs.length, 6, logs.join('\n'));
      for (const line of logs) {
        assert.ok(!line.includes('dummy'), line);
        assert.ok(!line.includes('googlevideo'), line);
        assert.ok(!line.includes('evil.example.com'), line);
      }
      assert.match(logs[0], /status=403/);
      assert.match(logs[1], /method=POST .* status=405/);
      assert.match(logs[2], /range=bytes=0-3 status=403/);
      assert.match(logs[3], /method=HEAD .* status=200/);
      assert.match(logs[4], /route=seg\.aac .* status=200/);
      assert.match(logs[5], /status=502/);
    },
  );

  // A throwing logger must not break the response.
  await withServer(
    {
      fetchImpl: async () =>
        new Response('AUDIO', {
          status: 206,
          headers: { 'content-type': 'audio/mp4', 'content-length': '5' },
        }),
      logStreamProxy: () => {
        throw new Error('logger down');
      },
    },
    async (baseUrl) => {
      const target =
        'https://rr4---sn-test.googlevideo.com/videoplayback?clen=100';
      const res = await fetch(
        `${baseUrl}/api/stream-proxy?url=${encodeURIComponent(target)}`,
        { headers: { Range: 'bytes=0-' } },
      );
      assert.equal(res.status, 206);
      assert.equal(await res.text(), 'AUDIO');
    },
  );
});

test('isSpaHandlePath and SPA fallback serve index.html for dotted handles while keeping missing assets 404', async () => {
  assert.equal(isSpaHandlePath('/@t.m.revolution'), true);
  assert.equal(isSpaHandlePath('/@a.b.c/'), true);
  assert.equal(isSpaHandlePath('/@t.m.revolution/videos'), true);
  assert.equal(isSpaHandlePath('/@t.m.revolution//videos'), true);
  assert.equal(isSpaHandlePath('/@%E3%81%82.%E3%81%84'), true);
  assert.equal(isSpaHandlePath('/@'), false);
  assert.equal(isSpaHandlePath('/@foo/bar.js'), false);
  assert.equal(isSpaHandlePath('/@foo/videos/extra'), false);
  assert.equal(isSpaHandlePath('/missing.js'), false);
  assert.equal(isSpaHandlePath('/assets/logo.png'), false);

  await withServer({}, async (baseUrl) => {
    for (const route of [
      '/watch?v=dQw4w9WgXcQ&t=90',
      '/dQw4w9WgXcQ',
      '/shorts/dQw4w9WgXcQ',
      '/live/dQw4w9WgXcQ',
      '/playlist?list=PL1234',
      '/browse/MPREb_1234',
      '/channel/UC1234',
      '/@t.m.revolution',
      '/@t.m.revolution/',
      '/@t.m.revolution/videos',
      '/@%E3%81%82.%E3%81%84',
    ]) {
      const res = await fetch(`${baseUrl}${route}`);
      assert.equal(res.status, 200, `${route} should fall back to index.html`);
      assert.equal(res.headers.get('x-robots-tag'), 'noindex, nofollow');
      assert.equal(
        res.headers.get('cache-control'),
        'no-store, no-cache, must-revalidate',
      );
      assert.match(await res.text(), /<title>Kotone<\/title>/);
    }

    for (const missing of [
      '/missing.js',
      '/assets/missing.png',
      '/@foo/bar.js',
      '/@t.m.revolution/videos/extra.js',
    ]) {
      const res = await fetch(`${baseUrl}${missing}`);
      assert.equal(res.status, 404, `${missing} should remain 404`);
      assert.equal(res.headers.get('x-robots-tag'), 'noindex, nofollow');
    }

    // Extensionless unsupported paths still load the SPA so the app opens Home.
    for (const fallback of ['/@', '/@foo/a/b', '/feed/history']) {
      const res = await fetch(`${baseUrl}${fallback}`);
      assert.equal(res.status, 200, `${fallback} should load index.html`);
      assert.equal(res.headers.get('x-robots-tag'), 'noindex, nofollow');
    }
  });
});

test('/api/ytm-proxy navigation/resolve_url rebuilds allowed payloads and rejects bypasses', async () => {
  assert.ok(ALLOWED_INNERTUBE_ENDPOINTS.has('navigation/resolve_url'));
  assert.equal(
    normalizeAllowedResolveUrl('https://music.youtube.com/@t.m.revolution'),
    'https://music.youtube.com/@t.m.revolution',
  );
  assert.equal(
    normalizeAllowedResolveUrl('https://www.youtube.com/@t.m.revolution'),
    'https://music.youtube.com/@t.m.revolution',
  );
  assert.equal(
    normalizeAllowedResolveUrl(
      'https://music.youtube.com/playlist?list=OLAK5uy_abc-123',
    ),
    'https://music.youtube.com/playlist?list=OLAK5uy_abc-123',
  );
  assert.equal(
    normalizeAllowedResolveUrl('https://music.youtube.com:8443/@t.m.revolution'),
    null,
  );
  assert.equal(
    normalizeAllowedResolveUrl('https://evil.example/@t.m.revolution'),
    null,
  );
  assert.equal(
    normalizeAllowedResolveUrl('http://music.youtube.com/@t.m.revolution'),
    null,
  );
  assert.equal(
    normalizeAllowedResolveUrl('https://user@music.youtube.com/@t.m.revolution'),
    null,
  );
  assert.equal(
    normalizeAllowedResolveUrl('https://music.youtube.com/playlist?list=PL123'),
    null,
  );
  assert.equal(
    normalizeAllowedResolveUrl(
      'https://music.youtube.com/playlist?list=OLAK5uy_abc&extra=1',
    ),
    null,
  );

  const seenCalls = [];
  const mockFetch = async (url, init) => {
    seenCalls.push({ url, init });
    return new Response(
      JSON.stringify({
        endpoint: { browseEndpoint: { browseId: 'UCBNOzZyvrP265DFInTvnLYw' } },
      }),
      { status: 200, headers: { 'content-type': 'application/json' } },
    );
  };

  await withServer({ fetchImpl: mockFetch }, async (baseUrl) => {
    // Allowed request with extra top-level key: extra key must be stripped,
    // Content-Type normalized to JSON, and URL normalized.
    const okRes = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json; charset=utf-8' },
        body: JSON.stringify({
          context: { client: { clientName: 'WEB_REMIX' } },
          url: 'https://www.youtube.com/@t.m.revolution',
          extraField: 'must-be-stripped',
        }),
      },
    );
    assert.equal(okRes.status, 200);
    assert.equal(okRes.headers.get('x-robots-tag'), 'noindex, nofollow');
    assert.equal(seenCalls.length, 1);
    assert.equal(
      seenCalls[0].url,
      'https://music.youtube.com/youtubei/v1/navigation/resolve_url?prettyPrint=false',
    );
    assert.equal(
      seenCalls[0].init.headers['Content-Type'],
      'application/json; charset=utf-8',
    );
    assert.deepEqual(JSON.parse(seenCalls[0].init.body.toString('utf8')), {
      context: { client: { clientName: 'WEB_REMIX' } },
      url: 'https://music.youtube.com/@t.m.revolution',
    });

    // Allowed OLAK5uy_ request without query string still forwards ?prettyPrint=false.
    const okOlak = await fetch(
      `${baseUrl}/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url`,
      {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          url: 'https://music.youtube.com/playlist?list=OLAK5uy_abc123',
        }),
      },
    );
    assert.equal(okOlak.status, 200);
    assert.equal(seenCalls.length, 2);
    assert.equal(
      seenCalls[1].url,
      'https://music.youtube.com/youtubei/v1/navigation/resolve_url?prettyPrint=false',
    );

    // Rejections: www host alias, non-JSON (protobuf), extra query (?url=),
    // port in URL, arbitrary host, non-OLAK playlist.
    const rejectedCases = [
      {
        name: 'www host alias',
        path: '/api/ytm-proxy/www/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: 'https://music.youtube.com/@t.m.revolution' }),
      },
      {
        name: 'protobuf content-type',
        path: '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        headers: { 'Content-Type': 'application/x-protobuf' },
        body: JSON.stringify({ url: 'https://music.youtube.com/@t.m.revolution' }),
      },
      {
        name: 'query parameter smuggling ?url=',
        path: '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false&url=https://evil.example',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: 'https://music.youtube.com/@t.m.revolution' }),
      },
      {
        name: 'default port in target url',
        path: '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: 'https://music.youtube.com:443/@t.m.revolution' }),
      },
      {
        name: 'non-default port in target url',
        path: '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: 'https://music.youtube.com:8443/@t.m.revolution' }),
      },
      {
        name: 'arbitrary external host',
        path: '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: 'https://evil.example/@t.m.revolution' }),
      },
      {
        name: 'non-OLAK playlist',
        path: '/api/ytm-proxy/music/youtubei/v1/navigation/resolve_url?prettyPrint=false',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ url: 'https://music.youtube.com/playlist?list=PL1234' }),
      },
    ];
    for (const c of rejectedCases) {
      const res = await fetch(`${baseUrl}${c.path}`, {
        method: 'POST',
        headers: c.headers,
        body: c.body,
      });
      assert.equal(res.status, 403, `${c.name} must be rejected with 403`);
      assert.equal(res.headers.get('x-robots-tag'), 'noindex, nofollow');
    }
    assert.equal(seenCalls.length, 2, 'rejected requests must never hit upstream');
  });
});
