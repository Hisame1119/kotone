import assert from 'node:assert/strict';
import test from 'node:test';

import { resolveAllowedLyricsProxyTarget } from './lyrics_proxy.mjs';

test('resolveAllowedLyricsProxyTarget allows lrchub, netease, and kugou whitelisted endpoints', () => {
  const lrchub = resolveAllowedLyricsProxyTarget(
    new URL('http://localhost:8765/api/lyrics-proxy/lrchub/api/lyrics?track=Lemon&artist=Kenshi'),
  );
  assert.equal(lrchub?.provider, 'lrchub');
  assert.equal(
    lrchub?.targetUrl,
    'https://lrchub.coreone.work/api/lyrics?track=Lemon&artist=Kenshi',
  );

  const netease = resolveAllowedLyricsProxyTarget(
    new URL('http://localhost:8765/api/lyrics-proxy/netease/api/song/lyric/v1?id=123&lv=-1'),
  );
  assert.equal(netease?.provider, 'netease');
  assert.equal(
    netease?.targetUrl,
    'https://music.163.com/api/song/lyric/v1?id=123&lv=-1',
  );
  assert.equal(netease?.headers.Referer, 'https://music.163.com');

  const kugou = resolveAllowedLyricsProxyTarget(
    new URL('http://localhost:8765/api/lyrics-proxy/kugou/download?id=1&accesskey=abc&fmt=lrc'),
  );
  assert.equal(kugou?.provider, 'kugou');
  assert.equal(
    kugou?.targetUrl,
    'https://lyrics.kugou.com/download?id=1&accesskey=abc&fmt=lrc',
  );
});

test('resolveAllowedLyricsProxyTarget rejects unknown providers, disallowed paths, and traversal', () => {
  assert.equal(
    resolveAllowedLyricsProxyTarget(
      new URL('http://localhost:8765/api/lyrics-proxy/evil/api/lyrics'),
    ),
    null,
  );
  assert.equal(
    resolveAllowedLyricsProxyTarget(
      new URL('http://localhost:8765/api/lyrics-proxy/lrchub/api/cloud/secret'),
    ),
    null,
  );
  assert.equal(
    resolveAllowedLyricsProxyTarget(
      new URL('http://localhost:8765/api/lyrics-proxy/netease/api/..%2Fadmin'),
    ),
    null,
  );
  assert.equal(
    resolveAllowedLyricsProxyTarget(
      new URL('http://localhost:8765/api/lyrics-proxy/kugou/'),
    ),
    null,
  );
  assert.equal(
    resolveAllowedLyricsProxyTarget(
      new URL('http://localhost:8765/api/lyrics-proxy/constructor/a'),
    ),
    null,
  );
  assert.equal(
    resolveAllowedLyricsProxyTarget(
      new URL('http://localhost:8765/api/lyrics-proxy/__proto__/a'),
    ),
    null,
  );
});
