/**
 * Web 版向けの歌詞プロバイダ CORS プロキシ（厳格なホスト・パス許可リスト方式）。
 */

const ALLOWED_LYRICS_UPSTREAMS = Object.assign(Object.create(null), {
  lrchub: {
    origin: 'https://lrchub.coreone.work',
    allowedPaths: new Set(['/api/lyrics', '/api/search']),
    headers: {
      Accept: 'application/json',
      'User-Agent': 'YTM-Lyrics-Web/1.0',
    },
  },
  netease: {
    origin: 'https://music.163.com',
    allowedPaths: new Set(['/api/cloudsearch/pc', '/api/song/lyric/v1']),
    headers: {
      Accept: 'application/json',
      Referer: 'https://music.163.com',
      'User-Agent': 'Mozilla/5.0',
    },
  },
  kugou: {
    origin: 'https://lyrics.kugou.com',
    allowedPaths: new Set(['/search', '/download']),
    headers: {
      Accept: 'application/json',
      'User-Agent': 'Mozilla/5.0',
    },
  },
});

/**
 * `/api/lyrics-proxy/<provider>/<subpath>?...` を検証し、許可されたアップストリーム URL とヘッダを返す。
 * 許可外・パストラバーサル・不正形式の場合は null を返す。
 */
export function resolveAllowedLyricsProxyTarget(parsedUrl) {
  const prefix = '/api/lyrics-proxy/';
  if (!parsedUrl || !parsedUrl.pathname.startsWith(prefix)) {
    return null;
  }

  const rest = parsedUrl.pathname.slice(prefix.length);
  const slashIdx = rest.indexOf('/');
  if (slashIdx <= 0) {
    return null;
  }

  const providerKey = rest.slice(0, slashIdx).toLowerCase();
  if (!Object.hasOwn(ALLOWED_LYRICS_UPSTREAMS, providerKey)) {
    return null;
  }
  const config = ALLOWED_LYRICS_UPSTREAMS[providerKey];

  let subPath;
  try {
    subPath = decodeURIComponent(rest.slice(slashIdx));
  } catch {
    return null;
  }

  if (subPath.includes('..') || subPath.includes('\\') || !config.allowedPaths.has(subPath)) {
    return null;
  }

  const targetUrl = new URL(subPath, config.origin);
  targetUrl.search = parsedUrl.search || '';
  if (targetUrl.origin !== config.origin || !config.allowedPaths.has(targetUrl.pathname)) {
    return null;
  }

  return {
    provider: providerKey,
    targetUrl: targetUrl.toString(),
    headers: { ...config.headers },
  };
}
