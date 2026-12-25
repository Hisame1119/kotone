import assert from 'node:assert/strict';
import test from 'node:test';

import {
  detectSegmentContentType,
  rewriteHlsMediaPlaylist,
  selectBestAudioPlaylistUrl,
} from './hls_proxy.mjs';

test('selectBestAudioPlaylistUrl picks GROUP-ID="234" over "233" and ignores non-audio', () => {
  const master = [
    '#EXTM3U',
    '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/sub.vtt",TYPE=SUBTITLES,GROUP-ID="caps",NAME="JA"',
    '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/audio_233.m3u8",TYPE=AUDIO,GROUP-ID="233",DEFAULT=YES',
    '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/audio_234.m3u8",TYPE=AUDIO,GROUP-ID="234",DEFAULT=NO',
    '#EXT-X-STREAM-INF:BANDWIDTH=128000,AUDIO="234"',
    'https://manifest.googlevideo.com/video_134.m3u8',
  ].join('\n');

  assert.equal(
    selectBestAudioPlaylistUrl(master, 'https://manifest.googlevideo.com/master.m3u8'),
    'https://manifest.googlevideo.com/audio_234.m3u8',
  );

  const numericFallback = [
    '#EXTM3U',
    '#EXT-X-MEDIA:URI="/audio_140.m3u8",TYPE=AUDIO,GROUP-ID="140"',
    '#EXT-X-MEDIA:URI="/audio_235.m3u8",TYPE=AUDIO,GROUP-ID="235"',
  ].join('\n');
  assert.equal(
    selectBestAudioPlaylistUrl(numericFallback, 'https://manifest.googlevideo.com/master.m3u8'),
    'https://manifest.googlevideo.com/audio_235.m3u8',
  );

  const nonAudioOnly = [
    '#EXTM3U',
    '#EXT-X-MEDIA:URI="https://manifest.googlevideo.com/v.m3u8",TYPE=VIDEO,GROUP-ID="234"',
  ].join('\n');
  assert.equal(selectBestAudioPlaylistUrl(nonAudioOnly), null);
});

test('rewriteHlsMediaPlaylist rewrites allowed segment & map/key URLs and skips disallowed hosts', () => {
  const playlist = [
    '#EXTM3U',
    '#EXT-X-VERSION:3',
    '#EXT-X-PLAYLIST-TYPE:VOD',
    '#EXT-X-TARGETDURATION:6',
    '#EXT-X-MAP:URI="https://rr4---sn.googlevideo.com/init.mp4"',
    '#EXT-X-KEY:METHOD=AES-128,URI="https://rr4---sn.googlevideo.com/key.bin"',
    '#EXTINF:5.12,',
    'https://rr4---sn.googlevideo.com/seg0.ts?itag=234',
    '#EXTINF:3.84,',
    '/relative/seg1.ts',
    '#EXTINF:2.00,',
    'https://evil.example.com/blocked.ts',
    '#EXT-X-ENDLIST',
  ].join('\n');

  const rewritten = rewriteHlsMediaPlaylist(
    playlist,
    'https://manifest.googlevideo.com/api/manifest/index.m3u8',
    {
      isAllowedUrl: (url) => {
        const host = new URL(url).hostname;
        return host === 'googlevideo.com' || host.endsWith('.googlevideo.com');
      },
    },
  );

  const lines = rewritten.split('\n');
  assert.equal(lines[2], '#EXT-X-PLAYLIST-TYPE:VOD');
  assert.equal(
    lines[4],
    `#EXT-X-MAP:URI="/api/stream-proxy/seg.aac?url=${encodeURIComponent('https://rr4---sn.googlevideo.com/init.mp4')}"`,
  );
  assert.equal(
    lines[5],
    `#EXT-X-KEY:METHOD=AES-128,URI="/api/stream-proxy/seg.aac?url=${encodeURIComponent('https://rr4---sn.googlevideo.com/key.bin')}"`,
  );
  assert.equal(lines[6], '#EXTINF:5.12,');
  assert.equal(
    lines[7],
    `/api/stream-proxy/seg.aac?url=${encodeURIComponent('https://rr4---sn.googlevideo.com/seg0.ts?itag=234')}`,
  );
  assert.equal(
    lines[9],
    `/api/stream-proxy/seg.aac?url=${encodeURIComponent('https://manifest.googlevideo.com/relative/seg1.ts')}`,
  );
  assert.equal(lines[11], 'https://evil.example.com/blocked.ts');
  assert.equal(lines[12], '#EXT-X-ENDLIST');
});

test('detectSegmentContentType sniffs ID3/ADTS/TS/fMP4 and preserves specific upstream MIME', () => {
  const id3Adts = Uint8Array.from([0x49, 0x44, 0x33, 0x03, 0x00]);
  assert.equal(detectSegmentContentType(id3Adts, 'application/octet-stream'), 'audio/aac');

  const rawAdts = Uint8Array.from([0xff, 0xf1, 0x50, 0x80]);
  assert.equal(detectSegmentContentType(rawAdts, null), 'audio/aac');

  const mpegTs = Uint8Array.from([0x47, 0x40, 0x00, 0x10]);
  assert.equal(detectSegmentContentType(mpegTs, 'application/octet-stream'), 'video/mp2t');

  const fmp4 = Uint8Array.from([0x00, 0x00, 0x00, 0x18, 0x6d, 0x6f, 0x6f, 0x66]);
  assert.equal(detectSegmentContentType(fmp4, ''), 'audio/mp4');

  assert.equal(
    detectSegmentContentType(id3Adts, 'video/mp2t'),
    'video/mp2t',
  );
});
