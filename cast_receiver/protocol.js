// Message validation and the play order on the TV. No DOM and no Cast SDK here, so it runs in Node tests.

export const NAMESPACE = 'urn:x-cast:kotone.player';
export const VERSION = 1;
export const MAX_UPCOMING = 10;

const MAX_CHUNKS = 64;
// A Cast message cannot be larger than 64 KB, and no real song comes near two million characters.
const MAX_CHUNK_CHARS = 65536;
const MAX_LYRICS_CHARS = 2_000_000;
const MAX_DOCS = 40;
const MAX_PARTIAL = MAX_UPCOMING + 2;
const MAX_OFFSET_MS = 30000;

const text = (v, max = 500) => (typeof v === 'string' ? v.slice(0, max) : '');
const number = (v, fallback = 0) => (Number.isFinite(v) ? v : fallback);
const clamp = (v, lo, hi) => Math.min(hi, Math.max(lo, v));
/** Repeats of an item are numbered `key#1`, `key#2` and so on. */
const baseKey = (key) => key.replace(/#\d+$/, '');

/** Returns the URL only when it is https (and on an allowed host, when given). */
export function httpsUrl(value, hosts) {
  try {
    const url = new URL(value);
    if (url.protocol !== 'https:' || url.username || url.password) return '';
    if (hosts && !hosts.some((h) => url.hostname === h || url.hostname.endsWith(`.${h}`))) return '';
    return url.href;
  } catch {
    return '';
  }
}

const AUDIO_HOSTS = ['googlevideo.com'];

/** A playable item, or null when anything required is missing. */
export function parseItem(raw) {
  if (!raw || typeof raw.key !== 'string' || !raw.key || raw.key.length > 100) return null;
  const url = httpsUrl(raw.url, AUDIO_HOSTS);
  if (!url || !/^audio\/[a-z0-9.+-]+$/.test(raw.mime || '')) return null;
  return {
    key: raw.key,
    url,
    alt: httpsUrl(raw.alt, AUDIO_HOSTS),
    mime: raw.mime,
    title: text(raw.title),
    artist: text(raw.artist),
    art: httpsUrl(raw.art),
    durationMs: Math.max(0, number(raw.dur)),
  };
}

/** Current item and what follows it. The phone owns the order; this only walks through it. */
export class Playlist {
  current = null;
  upcoming = [];
  loop = false;
  #repeats = 0;

  load(item) {
    this.current = item;
    this.upcoming = [];
    this.loop = false;
    this.#repeats = 0;
  }

  /**
   * Replaces everything after `after`. When the TV has already moved on, items up to the current one are dropped.
   * Returns false when the list belongs to an item that is no longer relevant.
   */
  setUpcoming(after, items, loop = false) {
    if (!this.current || typeof after !== 'string') return false;
    const list = items.map(parseItem).filter(Boolean).slice(0, MAX_UPCOMING);
    if (baseKey(after) !== baseKey(this.current.key)) {
      const at = list.findIndex((i) => i.key === this.current.key);
      if (at < 0) return false;
      list.splice(0, at + 1);
    }
    this.upcoming = list;
    this.loop = loop === true;
    return true;
  }

  /** Moves to the next item and returns it, or null at the end. */
  advance() {
    if (!this.current) return null;
    if (this.loop) {
      this.current = { ...this.current, key: `${baseKey(this.current.key)}#${++this.#repeats}` };
      return this.current;
    }
    const next = this.upcoming.shift();
    if (!next) return null;
    this.current = next;
    return next;
  }

  clear() {
    this.current = null;
    this.upcoming = [];
    this.loop = false;
  }
}

/** Lyrics by item key. Repeats of an item (`key#2`) share the lyrics of the original. */
export class LyricsStore {
  tvOffsetMs = 0;
  #docs = new Map();
  #partial = new Map();

  get(key) {
    return typeof key === 'string' ? this.#docs.get(baseKey(key)) || null : null;
  }

  /** Adds one chunk. Returns the key when a document became complete, otherwise null. */
  addChunk(m) {
    const { key, rev, i, n, data } = m;
    if (typeof key !== 'string' || !key || key.length > 100 || typeof data !== 'string') return null;
    if (data.length > MAX_CHUNK_CHARS) return null;
    if (!Number.isInteger(rev) || !Number.isInteger(n) || n < 1 || n > MAX_CHUNKS) return null;
    if (!Number.isInteger(i) || i < 0 || i >= n) return null;
    const known = this.#docs.get(key);
    if (known && known.rev > rev) return null;
    let p = this.#partial.get(key);
    if (p && p.rev > rev) return null;
    if (!p || p.rev !== rev || p.parts.length !== n) {
      p = { rev, parts: new Array(n).fill(null), left: n, chars: 0 };
      this.#partial.delete(key);
      this.#partial.set(key, p);
      while (this.#partial.size > MAX_PARTIAL) this.#partial.delete(this.#partial.keys().next().value);
    }
    p.chars += data.length - (p.parts[i]?.length ?? 0);
    if (p.chars > MAX_LYRICS_CHARS) {
      this.#partial.delete(key);
      return null;
    }
    if (p.parts[i] === null) p.left--;
    p.parts[i] = data;
    if (p.left > 0) return null;
    this.#partial.delete(key);
    let raw;
    try {
      raw = JSON.parse(p.parts.join(''));
    } catch {
      return null;
    }
    this.#docs.delete(key);
    this.#docs.set(key, parseLyrics(raw, rev));
    while (this.#docs.size > MAX_DOCS) this.#docs.delete(this.#docs.keys().next().value);
    return key;
  }

  setOffset(key, offsetMs) {
    const doc = this.get(key);
    if (doc) doc.offsetMs = clamp(number(offsetMs), -MAX_OFFSET_MS, MAX_OFFSET_MS);
  }

  setTvOffset(offsetMs) {
    this.tvOffsetMs = clamp(number(offsetMs), -5000, 5000);
  }

  /** Forgets everything except the given items. */
  keep(keys) {
    const wanted = new Set(keys.map(baseKey));
    for (const map of [this.#docs, this.#partial]) {
      for (const key of [...map.keys()]) if (!wanted.has(key)) map.delete(key);
    }
  }
}

export function parseLyrics(raw, rev = 0) {
  const lines = (Array.isArray(raw?.lines) ? raw.lines : []).slice(0, 2000).map((l) => ({
    start: number(l?.s),
    end: number(l?.e),
    text: text(l?.t, 2000),
    words: (Array.isArray(l?.w) ? l.w : [])
      .slice(0, 400)
      .map((w) => ({ text: text(w?.t), start: number(w?.s), end: number(w?.e) })),
  }));
  const sync = raw?.sync === 'word' || raw?.sync === 'line' ? raw.sync : 'none';
  return {
    rev,
    sync: lines.length ? sync : 'none',
    offsetMs: clamp(number(raw?.offset), -MAX_OFFSET_MS, MAX_OFFSET_MS),
    lines,
    source: text(raw?.source, 100),
    submitter: text(raw?.submitter, 200),
    link: httpsUrl(raw?.link),
  };
}

/** Index of the line being sung at `ms`, or -1 before the first one. */
export function activeLine(lines, ms) {
  let lo = 0;
  let hi = lines.length;
  while (lo < hi) {
    const mid = (lo + hi) >> 1;
    if (lines[mid].start <= ms) lo = mid + 1;
    else hi = mid;
  }
  return lo - 1;
}

/** How far a word has been sung, from 0 to 1. */
export function wordProgress(word, ms) {
  if (word.end <= word.start) return ms >= word.start ? 1 : 0;
  return clamp((ms - word.start) / (word.end - word.start), 0, 1);
}

/** True when the first letter belongs to a right-to-left script. */
export function isRtl(value) {
  const letter = /\p{L}/u.exec(value);
  return !!letter && /[֐-ࣿיִ-﷿ﹰ-﻿]/.test(letter[0]);
}
