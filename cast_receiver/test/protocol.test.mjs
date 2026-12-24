import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { LyricsStore, Playlist, activeLine, httpsUrl, isRtl, parseItem, parseLyrics, wordProgress } from '../protocol.js';

const item = (key, extra = {}) => ({ key, url: `https://r1.googlevideo.com/${key}`, mime: 'audio/mp4', title: key, ...extra });

test('only https addresses are accepted', () => {
  for (const bad of ['http://a.com/', 'javascript:alert(1)', 'data:text/html,x', 'file:///etc/x', '', null, 'https://u:p@a.com/']) {
    assert.equal(httpsUrl(bad), '');
  }
  assert.equal(httpsUrl('https://a.com/x'), 'https://a.com/x');
});

test('audio must come from the expected host', () => {
  assert.ok(parseItem(item('a')));
  assert.equal(parseItem(item('a', { url: 'https://googlevideo.com.evil.example/a' })), null);
  assert.equal(parseItem(item('a', { url: 'https://evilgooglevideo.com/a' })), null);
  assert.equal(parseItem(item('a', { mime: 'text/html' })), null);
  assert.equal(parseItem(item('')), null);
  assert.equal(parseItem(item('a', { alt: 'http://r1.googlevideo.com/b', art: 'javascript:1' })).alt, '');
});

test('the list is walked in order and ends', () => {
  const p = new Playlist();
  assert.equal(p.advance(), null);
  p.load(parseItem(item('a')));
  assert.equal(p.setUpcoming('a', [item('b'), { key: 'broken' }, item('c')]), true);
  assert.equal(p.advance().key, 'b');
  assert.equal(p.advance().key, 'c');
  assert.equal(p.advance(), null);
  assert.equal(p.current.key, 'c');
});

test('a late list does not bring back songs that already played', () => {
  const p = new Playlist();
  p.load(parseItem(item('a')));
  p.setUpcoming('a', [item('b'), item('c')]);
  p.advance();
  assert.equal(p.setUpcoming('a', [item('b'), item('d')]), true);
  assert.deepEqual(p.upcoming.map((i) => i.key), ['d']);
  assert.equal(p.setUpcoming('x', [item('y')]), false);
  assert.deepEqual(p.upcoming.map((i) => i.key), ['d']);
});

test('at most ten songs are kept', () => {
  const p = new Playlist();
  p.load(parseItem(item('a')));
  p.setUpcoming('a', Array.from({ length: 15 }, (_, i) => item(`n${i}`)));
  assert.equal(p.upcoming.length, 10);
});

test('repeating numbers each round and can be switched off late', () => {
  const p = new Playlist();
  p.load(parseItem(item('a')));
  p.setUpcoming('a', [], true);
  assert.equal(p.advance().key, 'a#1');
  assert.equal(p.advance().key, 'a#2');
  assert.equal(p.setUpcoming('a#1', [item('b')]), true);
  assert.equal(p.advance().key, 'b');
});

const chunk = (key, rev, i, n, data) => ({ key, rev, i, n, data });

test('lyrics arrive in any order and older versions are ignored', () => {
  const s = new LyricsStore();
  const data = JSON.stringify({ sync: 'line', lines: [{ s: 1, e: 2, t: '<b>hi</b>' }] });
  assert.equal(s.addChunk(chunk('a', 2, 1, 2, data.slice(10))), null);
  assert.equal(s.addChunk(chunk('a', 1, 0, 1, data)), null);
  assert.equal(s.addChunk(chunk('a', 2, 0, 2, data.slice(0, 10))), 'a');
  assert.equal(s.get('a').lines[0].text, '<b>hi</b>');
  assert.equal(s.get('a#3'), s.get('a'));
  assert.equal(s.addChunk(chunk('a', 1, 0, 1, '{}')), null);
  assert.equal(s.get('a').rev, 2);
});

test('broken chunks are ignored', () => {
  const s = new LyricsStore();
  for (const m of [chunk('a', 1, 2, 2, ''), chunk('a', 1, 0, 0, ''), chunk('a', 1, 0, 1e6, ''), chunk('', 1, 0, 1, ''), chunk('a', 1, 0, 1, '{')]) {
    assert.equal(s.addChunk(m), null);
  }
  assert.equal(s.get('a'), null);
  assert.equal(s.get(null), null);
});

test('timing adjustments are limited and kept per song', () => {
  const s = new LyricsStore();
  s.addChunk(chunk('a', 1, 0, 1, JSON.stringify({ offset: 150, lines: [{ s: 1 }], sync: 'line' })));
  assert.equal(s.get('a').offsetMs, 150);
  s.setOffset('a', -200);
  s.setOffset('missing', 1);
  assert.equal(s.get('a').offsetMs, -200);
  s.setTvOffset(99999);
  assert.equal(s.tvOffsetMs, 5000);
  s.keep(['b']);
  assert.equal(s.get('a'), null);
});

test('unusable lyrics become plain', () => {
  assert.equal(parseLyrics(null).sync, 'none');
  assert.equal(parseLyrics({ sync: 'word', lines: [] }).sync, 'none');
  assert.equal(parseLyrics({ sync: 'line', lines: [null] }).lines[0].text, '');
  assert.equal(parseLyrics({ link: 'javascript:1' }).link, '');
});

test('line and word positions', () => {
  const lines = [{ start: 100 }, { start: 200 }, { start: 200 }, { start: 300 }];
  assert.equal(activeLine(lines, 99), -1);
  assert.equal(activeLine(lines, 100), 0);
  assert.equal(activeLine(lines, 250), 2);
  assert.equal(activeLine(lines, 999), 3);
  assert.equal(activeLine([], 5), -1);
  assert.equal(wordProgress({ start: 100, end: 200 }, 150), 0.5);
  assert.equal(wordProgress({ start: 100, end: 100 }, 100), 1);
  assert.equal(wordProgress({ start: 100, end: 200 }, 0), 0);
});

test('text direction follows the first letter', () => {
  assert.equal(isRtl('… هذا'), true);
  assert.equal(isRtl('Hello هذا'), false);
  assert.equal(isRtl('日本語'), false);
  assert.equal(isRtl('♪'), false);
});

test('lyrics cannot grow without limit', () => {
  const s = new LyricsStore();
  assert.equal(s.addChunk(chunk('a', 1, 0, 1, ' '.repeat(65537))), null);
  const big = ' '.repeat(65536);
  for (let i = 0; i < 31; i++) s.addChunk(chunk('a', 1, i, 32, big));
  assert.equal(s.addChunk(chunk('a', 1, 31, 32, '{}')), null);
  assert.equal(s.get('a'), null);
  for (let i = 0; i < 20; i++) s.addChunk(chunk(`p${i}`, 1, 0, 2, '{'));
  assert.equal(s.addChunk(chunk('p0', 1, 1, 2, '}')), null);
  assert.equal(s.addChunk(chunk('p19', 1, 1, 2, '}')), 'p19');
});

// The app's tests produce the same file, so that both sides are checked against one example.
test('messages of the phone are understood', () => {
  const example = JSON.parse(readFileSync(new URL('./phone_messages.json', import.meta.url), 'utf8'));
  const parsed = parseItem(example.item);
  assert.deepEqual(
    [parsed.key, parsed.url, parsed.alt, parsed.mime, parsed.title, parsed.artist, parsed.art, parsed.durationMs],
    [example.item.key, example.item.url, example.item.alt, 'audio/mp4', 'Title', 'Artist', example.item.art, 123456],
  );
  const lyrics = parseLyrics(example.lyrics);
  assert.deepEqual([lyrics.sync, lyrics.offsetMs, lyrics.source, lyrics.submitter, lyrics.link], [
    'word', 150, 'Unison', 'Submitter', example.lyrics.link,
  ]);
  assert.deepEqual(lyrics.lines[0].words[1], { text: 'world', start: 2000, end: 3000 });
});
