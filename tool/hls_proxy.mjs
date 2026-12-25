/**
 * Helpers for selecting audio-only YouTube HLS playlists, rewriting segment
 * URLs through the local proxy, and sniffing segment Content-Type headers.
 */

function resolvePlaylistUri(rawUri, baseUrl) {
  const trimmed = String(rawUri || '').trim();
  if (!trimmed) {
    return null;
  }
  if (!baseUrl) {
    return trimmed;
  }
  try {
    return new URL(trimmed, baseUrl).toString();
  } catch {
    return trimmed;
  }
}

export function selectBestAudioPlaylistUrl(masterM3u8, baseUrl) {
  if (!masterM3u8 || typeof masterM3u8 !== 'string') {
    return null;
  }

  let bestUrl = null;
  let bestGroupRank = null;
  const uriRegex = /URI="([^"]+)"/;
  const groupRegex = /GROUP-ID="([^"]+)"/;

  for (const rawLine of masterM3u8.split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line.startsWith('#EXT-X-MEDIA:') || !line.includes('TYPE=AUDIO')) {
      continue;
    }
    const uriMatch = line.match(uriRegex);
    if (!uriMatch) {
      continue;
    }
    const resolved = resolvePlaylistUri(uriMatch[1], baseUrl);
    if (!resolved) {
      continue;
    }

    const groupId = line.match(groupRegex)?.[1]?.trim() ?? '';
    if (groupId === '234') {
      return resolved;
    }

    if (/^\d+$/.test(groupId)) {
      const numericGroup = Number(groupId);
      if (bestGroupRank === null || numericGroup >= bestGroupRank) {
        bestGroupRank = numericGroup;
        bestUrl = resolved;
      }
    } else if (bestGroupRank === null) {
      bestUrl = resolved;
    }
  }

  return bestUrl;
}

export function rewriteHlsMediaPlaylist(mediaM3u8, baseUrl, options = {}) {
  if (!mediaM3u8 || typeof mediaM3u8 !== 'string') {
    return '';
  }

  const isAllowedUrl =
    typeof options.isAllowedUrl === 'function' ? options.isAllowedUrl : () => true;

  const toProxySegmentUrl = (rawUri) => {
    const resolved = resolvePlaylistUri(rawUri, baseUrl);
    if (!resolved || !isAllowedUrl(resolved)) {
      return rawUri;
    }
    return `/api/stream-proxy/seg.aac?url=${encodeURIComponent(resolved)}`;
  };

  const lines = mediaM3u8.split(/\r?\n/);
  const rewritten = lines.map((rawLine) => {
    const trimmed = rawLine.trim();
    if (!trimmed) {
      return '';
    }
    if (trimmed.startsWith('#')) {
      if (trimmed.startsWith('#EXT-X-MAP:') || trimmed.startsWith('#EXT-X-KEY:')) {
        return rawLine.replace(/URI="([^"]+)"/g, (_, innerUri) => {
          return `URI="${toProxySegmentUrl(innerUri)}"`;
        });
      }
      return rawLine;
    }
    return toProxySegmentUrl(trimmed);
  });

  return rewritten.join('\n');
}

export function detectSegmentContentType(
  firstChunk,
  upstreamContentType,
  fallbackType = 'audio/aac',
) {
  const rawCt = typeof upstreamContentType === 'string' ? upstreamContentType.trim() : '';
  const cleaned = rawCt.split(';')[0].trim().toLowerCase();
  if (cleaned && cleaned !== 'application/octet-stream') {
    return rawCt;
  }

  if (firstChunk && firstChunk.length > 0) {
    if (
      firstChunk.length >= 3 &&
      firstChunk[0] === 0x49 &&
      firstChunk[1] === 0x44 &&
      firstChunk[2] === 0x33
    ) {
      return 'audio/aac';
    }
    if (
      firstChunk.length >= 2 &&
      firstChunk[0] === 0xff &&
      (firstChunk[1] & 0xf0) === 0xf0
    ) {
      return 'audio/aac';
    }
    if (firstChunk[0] === 0x47) {
      return 'video/mp2t';
    }
    if (firstChunk.length >= 8) {
      const box = String.fromCharCode(
        firstChunk[4],
        firstChunk[5],
        firstChunk[6],
        firstChunk[7],
      );
      if (box === 'ftyp' || box === 'styp' || box === 'moof') {
        return 'audio/mp4';
      }
    }
  }

  return fallbackType;
}
