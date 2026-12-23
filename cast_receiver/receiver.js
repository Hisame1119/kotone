// Prototype Cast receiver for the TV lyrics feasibility check. Not for release.
// Nothing that identifies a song (titles, ids, URLs) may go into the log messages.
(() => {
  'use strict';
  const NS = 'urn:x-cast:kotone.probe';
  const MAX_CHUNKS = 64;
  const $ = (id) => document.getElementById(id);
  const els = { media: $('media'), lines: $('lines'), art: $('art'), title: $('title'), artist: $('artist'), credit: $('credit') };

  let log = (line) => console.log(line);
  let now = () => els.media.currentTime * 1000;

  // ---- lyrics store -------------------------------------------------------
  const docs = new Map(); // key -> { rev, sync, offset, lines, credit }
  const partial = new Map(); // key -> { rev, parts, count }
  let currentKey = null;

  const num = (v) => (Number.isFinite(v) ? v : 0);
  const text = (v) => (typeof v === 'string' ? v.slice(0, 2000) : '');

  function parseDoc(raw, rev) {
    const lines = (Array.isArray(raw.lines) ? raw.lines : []).slice(0, 2000).map((l) => ({
      s: num(l.s), e: num(l.e), t: text(l.t),
      w: (Array.isArray(l.w) ? l.w : []).slice(0, 400).map((w) => ({ t: text(w.t), s: num(w.s), e: num(w.e) })),
    }));
    return { rev, sync: raw.sync, offset: num(raw.offset), lines, credit: text(raw.credit) };
  }

  function onLyrics(m) {
    const { key, rev, i, n } = m;
    if (typeof key !== 'string' || typeof m.data !== 'string') return;
    if (!Number.isInteger(n) || n < 1 || n > MAX_CHUNKS || !Number.isInteger(i) || i < 0 || i >= n) return;
    let p = partial.get(key);
    if (!p || p.rev !== rev || p.parts.length !== n) partial.set(key, (p = { rev, parts: new Array(n), count: 0 }));
    if (p.parts[i] === undefined) p.count++;
    p.parts[i] = m.data;
    if (p.count < n) return;
    partial.delete(key);
    try {
      const doc = parseDoc(JSON.parse(p.parts.join('')), rev);
      docs.set(key, doc);
      log(`lyrics ok key=${key} chunks=${n} lines=${doc.lines.length} sync=${doc.sync}`);
      if (key === currentKey) show(key);
    } catch (e) {
      log(`lyrics bad key=${key} ${e.name}`);
    }
  }

  // ---- rendering ----------------------------------------------------------
  let doc = null;
  let rows = [];
  let active = -1;

  function setArt(url) {
    let ok = false;
    try { ok = new URL(url).protocol === 'https:'; } catch { /* ignore */ }
    if (ok) els.art.src = url; else els.art.removeAttribute('src');
  }

  function show(key) {
    currentKey = key;
    doc = docs.get(key) || null;
    active = -1;
    rows = [];
    els.lines.textContent = '';
    els.lines.style.transform = '';
    const synced = doc && doc.lines.length && (doc.sync === 'word' || doc.sync === 'line');
    els.credit.textContent = doc ? doc.credit : '';
    document.body.dataset.view = synced ? 'lyrics' : 'song';
    if (!synced) return;
    for (const line of doc.lines) {
      const row = document.createElement('div');
      row.className = 'line';
      const words = [];
      const letter = /\p{L}/u.exec(line.t);
      if (letter && /[֐-ࣿ]/.test(letter[0])) row.dir = 'rtl';
      if (doc.sync === 'word' && line.w.length) {
        row.classList.add('word');
        for (const w of line.w) {
          const span = document.createElement('span');
          span.className = 'w';
          span.textContent = w.t;
          row.appendChild(span);
          words.push({ el: span, s: w.s, e: w.e });
        }
      } else {
        row.textContent = line.t || '♪';
      }
      els.lines.appendChild(row);
      rows.push({ el: row, words });
    }
    place();
  }

  function place() {
    const box = els.lines.parentElement.clientHeight;
    const row = rows[Math.max(active, 0)];
    if (!row) return;
    const y = box * 0.42 - (row.el.offsetTop + row.el.offsetHeight / 2);
    els.lines.style.transform = `translate3d(0,${Math.round(y)}px,0)`;
  }

  let frames = 0;
  function tick() {
    frames++;
    if (doc && rows.length) {
      const t = now() + doc.offset;
      let k = -1;
      for (let i = 0; i < doc.lines.length && doc.lines[i].s <= t; i++) k = i;
      if (k !== active) {
        if (rows[active]) rows[active].el.classList.remove('on');
        active = k;
        if (rows[k]) rows[k].el.classList.add('on');
        place();
      }
      if (rows[k]) {
        for (const w of rows[k].words) {
          const p = w.e > w.s ? (t - w.s) / (w.e - w.s) : t >= w.s ? 1 : 0;
          w.el.classList.toggle('done', p >= 1);
          w.el.classList.toggle('now', p > 0 && p < 1);
          if (p > 0 && p < 1) w.el.style.setProperty('--p', `${(p * 100).toFixed(1)}%`);
        }
      }
    }
    requestAnimationFrame(tick);
  }

  function showSong(media) {
    const meta = (media && media.metadata) || {};
    els.title.textContent = text(meta.title);
    els.artist.textContent = text(meta.artist || meta.subtitle);
    setArt(meta.images && meta.images[0] && meta.images[0].url);
    document.body.classList.toggle('live', !!media && media.streamType === 'LIVE');
    show(media && media.customData && typeof media.customData.k === 'string' ? media.customData.k : '');
  }

  // ---- native HLS check ---------------------------------------------------
  // Shaka reads playlists with fetch, which needs CORS. A media element that
  // supports HLS by itself does not, so find out whether this TV has one.
  let nativeAudio = null;
  function nativeHls(url) {
    let host = '';
    try { const u = new URL(url); if (u.protocol === 'https:') host = u.hostname; } catch { /* ignore */ }
    if (!/(^|\.)(googlevideo|youtube)\.com$/.test(host)) return log('native refused');
    if (nativeAudio) nativeAudio.pause();
    const a = (nativeAudio = document.createElement('video'));
    log(`native canPlay=${a.canPlayType('application/vnd.apple.mpegurl') || 'no'}/${a.canPlayType('application/x-mpegURL') || 'no'}`);
    for (const ev of ['loadedmetadata', 'playing', 'stalled']) a.addEventListener(ev, () => log(`native ${ev}`));
    a.addEventListener('error', () => log(`native error code=${a.error && a.error.code}`));
    a.src = url;
    a.play().catch((e) => log(`native play ${e.name}`));
    const start = a.currentTime;
    setTimeout(() => {
      if (a !== nativeAudio) return;
      log(`native after 15s moved=${(a.currentTime - start).toFixed(1)}s ready=${a.readyState} paused=${a.paused}`);
    }, 15000);
  }

  // ---- entry points -------------------------------------------------------
  requestAnimationFrame(tick);
  if (new URLSearchParams(location.search).has('demo')) return demo();

  const sdk = document.createElement('script');
  sdk.src = 'https://www.gstatic.com/cast/sdk/libs/caf_receiver/v3/cast_receiver_framework.js';
  sdk.onload = start;
  document.head.appendChild(sdk);

  function start() {
    const { framework } = cast;
    const context = framework.CastReceiverContext.getInstance();
    const player = context.getPlayerManager();
    const pending = [];
    log = (line) => {
      const m = { v: 1, type: 'log', line };
      if (context.getSenders().length) context.sendCustomMessage(NS, undefined, m);
      else if (pending.length < 100) pending.push(m);
    };
    const seen = new Set();
    document.addEventListener('securitypolicyviolation', (e) => {
      let host = e.blockedURI;
      try { host = new URL(e.blockedURI).host; } catch { /* keyword such as "eval" */ }
      const id = `${e.effectiveDirective} ${host}`;
      if (!seen.has(id)) { seen.add(id); log(`csp ${id}`); }
    });

    player.setMediaElement(els.media);
    const E = framework.events.EventType;
    player.addEventListener(E.ERROR, (e) => log(`error detailed=${e.detailedErrorCode} reason=${e.reason || ''}`));
    player.addEventListener(E.PLAYER_LOADING, () => showSong(player.getMediaInformation()));
    player.addEventListener(E.PLAYER_LOAD_COMPLETE, () => showSong(player.getMediaInformation()));
    player.addEventListener(E.PLAYING, () => { document.body.classList.remove('paused'); log(`playing key=${currentKey} lyrics=${docs.has(currentKey)}`); });
    player.addEventListener(E.PAUSE, () => document.body.classList.add('paused'));
    player.addEventListener(E.MEDIA_FINISHED, (e) => {
      log(`finished key=${currentKey} reason=${e.endedReason}`);
      if (player.getPlayerState() === framework.messages.PlayerState.IDLE) document.body.dataset.view = 'idle';
    });
    let last = -1;
    let at = 0;
    now = () => {
      // The media clock advances in steps on some TVs, so fill in between.
      const t = els.media.currentTime;
      if (t !== last || els.media.paused) { last = t; at = performance.now(); return t * 1000; }
      return t * 1000 + Math.min(performance.now() - at, 400);
    };

    context.addEventListener(framework.system.EventType.SENDER_CONNECTED, () => {
      const q = player.getQueueManager();
      log(`hello state=${player.getPlayerState()} key=${currentKey} pos=${Math.round(els.media.currentTime)} queue=${q ? q.getItems().length : 0} docs=${docs.size}`);
      for (const m of pending.splice(0)) context.sendCustomMessage(NS, undefined, m);
    });
    context.addEventListener(framework.system.EventType.SENDER_DISCONNECTED, (e) => {
      pending.push({ v: 1, type: 'log', line: `sender left reason=${e.reason}` });
    });
    context.addCustomMessageListener(NS, (e) => {
      let m = e.data;
      if (typeof m === 'string') { try { m = JSON.parse(m); } catch { return; } }
      if (!m || m.v !== 1) return;
      if (m.type === 'lyrics') onLyrics(m);
      else if (m.type === 'size') log(`size ok chars=${text(m.pad) && m.pad.length}`);
      else if (m.type === 'nativeHls') nativeHls(m.url);
    });
    setInterval(() => {
      if (player.getPlayerState() === framework.messages.PlayerState.PLAYING) log(`fps=${Math.round(frames / 10)}`);
      frames = 0;
    }, 10000);

    const options = new framework.CastReceiverOptions();
    options.customNamespaces = { [NS]: framework.system.MessageType.JSON };
    context.start(options);
    log(`ready sdk=${framework.VERSION || ''} ${innerWidth}x${innerHeight} chrome=${(/Chrome\/(\d+)/.exec(navigator.userAgent) || [])[1]}`);
  }

  // Plays made-up lines against a fake clock so the layout can be checked in a browser.
  function demo() {
    const q = new URLSearchParams(location.search);
    const kind = q.get('demo') || 'word';
    const samples = [
      'これは表示を確かめるための見本です', 'The current line grows and fills word by word',
      'とても長い行が画面の端まで届いたときに、文字が切れずにきれいに折り返されるかどうかを確かめるための文章です',
      'هذا سطر تجريبي للتحقق من الاتجاه', 'Short line', '最後の行です',
    ];
    const lines = samples.map((t, i) => {
      const s = 1000 + i * 5000;
      const parts = /[぀-ヿ一-龯]/.test(t) ? t.match(/.{1,3}/g) : t.split(/(?<= )/);
      const d = 4500 / parts.length;
      return { s, e: s + 4500, t, w: parts.map((p, k) => ({ t: p, s: s + k * d, e: s + (k + 1) * d })) };
    });
    const t0 = performance.now();
    const fixed = Number(q.get('t'));
    now = () => (q.has('t') ? fixed : (performance.now() - t0) % 32000);
    const data = JSON.stringify({ sync: kind, offset: 0, lines, credit: 'Lyrics: sample / submitter' });
    const half = Math.ceil(data.length / 2);
    onLyrics({ key: 'demo', rev: 1, i: 1, n: 2, data: data.slice(half) });
    onLyrics({ key: 'demo', rev: 1, i: 0, n: 2, data: data.slice(0, half) });
    showSong({ streamType: kind === 'live' ? 'LIVE' : 'BUFFERED', metadata: { title: 'Sample title サンプル', artist: 'Sample artist' }, customData: { k: kind === 'live' ? '' : 'demo' } });
    document.body.classList.toggle('paused', q.has('paused'));
  }
})();
