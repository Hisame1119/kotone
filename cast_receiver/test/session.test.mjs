import assert from 'node:assert/strict';
import { test } from 'node:test';
import { Session } from '../session.js';

const item = (key, extra = {}) => ({ key, url: `https://r1.googlevideo.com/${key}`, mime: 'audio/mp4', title: key, dur: 1000, ...extra });
const settle = () => new Promise((r) => setImmediate(r));

function setup() {
  const calls = [];
  const sent = [];
  const timers = [];
  let fail = () => false;
  const player = {
    pos: 0,
    id: undefined,
    load(i, at, play) {
      calls.push(`load ${i.url.split('/').pop()} ${at} ${play}`);
      this.pos = at;
      this.id = i.id;
      return fail(i) ? Promise.reject(new Error('x')) : Promise.resolve();
    },
    play: () => calls.push('play'),
    pause: () => calls.push('pause'),
    seek: (ms) => calls.push(`seek ${ms}`),
    stop: () => calls.push('stop'),
    positionMs: () => player.pos,
    durationMs: () => 0,
  };
  const view = { shown: [], paused: null, show(i, doc) { this.shown.push([i.key, !!doc]); }, idle() { this.shown.push('idle'); }, setPaused(p) { this.paused = p; } };
  const s = new Session({ player, view, send: (m) => sent.push(m), setTimer: (fn, ms) => timers.push({ fn, ms }), clearTimer: () => timers.pop() });
  const on = Object.fromEntries(['Playing', 'Paused', 'Finished', 'Error'].map((n) => [n, (id = player.id, ...rest) => s[`on${n}`](id, ...rest)]));
  const say = (m) => s.handle({ v: 1, ...m });
  return { s, on, say, calls, sent, timers, player, view, failWhen: (f) => (fail = f), last: () => sent.at(-1) };
}

test('a song loads, plays and moves on by itself', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), pos: 500, play: true });
  assert.deepEqual([t.last().status, t.last().key, t.last().pos], ['loading', 'a', 500]);
  await settle();
  t.on.Playing();
  assert.equal(t.last().status, 'playing');
  t.say({ type: 'upcoming', after: 'a', items: [item('b')] });
  assert.equal(t.last().left, 1);
  t.on.Finished();
  assert.deepEqual([t.last().status, t.last().key], ['loading', 'b']);
  await settle();
  t.on.Playing();
  t.on.Finished();
  assert.deepEqual([t.last().status, t.last().key, t.last().play], ['ended', 'b', false]);
  assert.equal(t.view.shown.at(-1), 'idle');
});

test('the pause that comes with the end of a song does not stop the next one', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: true });
  await settle();
  t.on.Playing();
  t.say({ type: 'upcoming', after: 'a', items: [item('b')] });
  t.on.Paused(undefined, true);
  assert.equal(t.last().status, 'playing');
  t.on.Finished();
  assert.equal(t.calls.at(-1), 'load b 0 true');
  await settle();
  assert.equal(t.calls.at(-1), 'play');
});

test('play and pause pressed while loading win', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: false });
  t.say({ type: 'play' });
  await settle();
  assert.equal(t.calls.at(-1), 'play');
  t.say({ type: 'load', item: item('b'), play: true });
  t.say({ type: 'pause' });
  await settle();
  assert.equal(t.calls.at(-1), 'pause');
  assert.equal(t.last().status, 'paused');
});

test('a load that was replaced has no effect', async () => {
  const t = setup();
  t.failWhen((i) => i.key === 'a');
  t.say({ type: 'load', item: item('a'), play: true });
  t.say({ type: 'load', item: item('b'), play: true });
  await settle();
  assert.equal(t.last().key, 'b');
  assert.equal(t.sent.some((m) => m.status === 'error'), false);
});

test('the other address is tried once, then the phone is told', async () => {
  const t = setup();
  t.failWhen(() => true);
  t.say({ type: 'load', item: item('a', { alt: 'https://r1.googlevideo.com/a2' }), pos: 300, play: true });
  await settle();
  await settle();
  assert.deepEqual(t.calls, ['load a 300 true', 'load a2 300 true']);
  assert.deepEqual([t.last().status, t.last().pos], ['error', 300]);
});

test('without a phone a broken song is skipped', async () => {
  const t = setup();
  t.failWhen((i) => i.key === 'b');
  t.s.hasSender = () => false;
  t.say({ type: 'load', item: item('a'), play: true });
  t.say({ type: 'upcoming', after: 'a', items: [item('b'), item('c')] });
  await settle();
  t.on.Playing();
  t.on.Finished();
  await settle();
  assert.equal(t.last().key, 'c');
});

test('pausing on the TV is reported', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: true });
  await settle();
  t.on.Playing();
  t.on.Paused();
  assert.deepEqual([t.last().status, t.last().play], ['paused', false]);
  assert.equal(t.view.paused, true);
});

test('seeking after the end starts again', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: true });
  await settle();
  t.on.Playing();
  t.on.Finished();
  t.say({ type: 'seek', pos: 0 });
  t.say({ type: 'play' });
  await settle();
  assert.equal(t.calls.at(-1), 'play');
});

test('the sleep timer pauses and can be cancelled', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: true });
  await settle();
  t.on.Playing();
  t.say({ type: 'sleep', ms: 5000 });
  assert.equal(t.timers[0].ms, 5000);
  t.say({ type: 'sleep', ms: null });
  assert.equal(t.timers.length, 0);
  t.say({ type: 'sleep', ms: 10 });
  t.timers[0].fn();
  assert.equal(t.calls.at(-1), 'pause');
});

test('lyrics follow the song with both adjustments', () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), pos: 1000, play: true });
  t.say({ type: 'upcoming', after: 'a', items: [item('b')] });
  const data = JSON.stringify({ sync: 'line', offset: 100, lines: [{ s: 0, t: 'x' }] });
  t.say({ type: 'lyrics', key: 'b', rev: 1, i: 0, n: 1, data });
  assert.deepEqual(t.view.shown.at(-1), ['a', false]);
  t.say({ type: 'lyrics', key: 'a', rev: 1, i: 0, n: 1, data });
  assert.deepEqual(t.view.shown.at(-1), ['a', true]);
  t.say({ type: 'tvOffset', ms: 250 });
  assert.equal(t.s.lyricsPositionMs, 1350);
  t.say({ type: 'offset', key: 'a', ms: -50 });
  assert.equal(t.s.lyricsPositionMs, 1200);
});

test('stop clears everything', () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: true });
  t.say({ type: 'stop' });
  assert.deepEqual([t.last().status, t.last().key], ['idle', null]);
  t.on.Paused();
  t.on.Finished();
  t.on.Error();
  assert.equal(t.last().status, 'idle');
});

test('unknown or broken messages are ignored', () => {
  const t = setup();
  for (const m of [null, '{', 5, {}, { v: 2, type: 'load', item: item('a') }, { v: 1, type: 'nope' }]) t.s.handle(m);
  assert.equal(t.sent.length, 0);
  t.say({ type: 'load', item: { key: 'z', url: 'http://x' } });
  assert.deepEqual(t.last(), { v: 1, type: 'rejected', key: 'z' });
  t.s.handle(JSON.stringify({ v: 1, type: 'hello' }));
  assert.equal(t.last().type, 'state');
});

test('late events from a replaced song are ignored', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a'), play: true });
  await settle();
  t.on.Playing();
  const old = t.player.id;
  t.say({ type: 'load', item: item('b', { alt: 'https://r1.googlevideo.com/b2' }), play: true });
  t.on.Error(old);
  t.on.Playing(old);
  assert.deepEqual([t.last().status, t.last().key, t.calls.at(-1)], ['loading', 'b', 'load b 0 true']);
  await settle();
  t.on.Playing();
  t.on.Finished(old);
  t.on.Paused(old);
  t.s.onError(undefined);
  assert.deepEqual([t.last().status, t.last().key], ['playing', 'b']);
});

test('an error after loading started uses the other address', async () => {
  const t = setup();
  t.say({ type: 'load', item: item('a', { alt: 'https://r1.googlevideo.com/a2' }), play: true });
  await settle();
  const first = t.player.id;
  t.on.Error();
  assert.equal(t.calls.at(-1), 'load a2 0 true');
  t.on.Error(first);
  assert.equal(t.last().status, 'loading');
  await settle();
  t.on.Error();
  assert.equal(t.last().status, 'error');
});

test('a new song drops the lyrics of the previous list', () => {
  const t = setup();
  const data = JSON.stringify({ sync: 'line', lines: [{ s: 0, t: 'x' }] });
  t.say({ type: 'load', item: item('a'), play: true });
  t.say({ type: 'lyrics', key: 'a', rev: 1, i: 0, n: 1, data });
  t.say({ type: 'lyrics', key: 'old', rev: 1, i: 0, n: 2, data });
  t.say({ type: 'load', item: item('b'), play: true });
  assert.equal(t.s.lyrics.get('a'), null);
  t.say({ type: 'lyrics', key: 'old', rev: 1, i: 1, n: 2, data: '' });
  assert.equal(t.s.lyrics.get('old'), null);
});
