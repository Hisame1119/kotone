// Turns messages from the phone and player events into playback. The player, view and clock are passed in for tests.
import { LyricsStore, Playlist, VERSION, parseItem } from './protocol.js?v=2';

/**
 * Player events carry the `id` of the load they belong to, so that late ones from a replaced song are ignored.
 *
 * `player`: { load(item with id, positionMs, play) -> Promise, play(), pause(), seek(ms), stop(), positionMs(), durationMs() }
 * `send`: posts a message to the connected phones.
 */
export class Session {
  playlist = new Playlist();
  lyrics = new LyricsStore();
  status = 'idle';

  #player;
  #view;
  #send;
  #setTimer;
  #clearTimer;
  #sleep = null;
  #loadId = 0;
  #wantPlay = false;
  #usedAlt = false;
  #restoreMs = 0;

  constructor({ player, view, send, setTimer = setTimeout, clearTimer = clearTimeout }) {
    this.#player = player;
    this.#view = view;
    this.#send = send;
    this.#setTimer = (fn, ms) => setTimer(fn, ms);
    this.#clearTimer = (id) => clearTimer(id);
  }

  get lyricsPositionMs() {
    const doc = this.lyrics.get(this.playlist.current?.key);
    return this.#player.positionMs() + (doc?.offsetMs ?? 0) + this.lyrics.tvOffsetMs;
  }

  /** Sends the current state. The phone relies on this alone to follow the TV. */
  report() {
    const item = this.playlist.current;
    const loading = this.status === 'loading';
    this.#send({
      v: VERSION,
      type: 'state',
      key: item?.key ?? null,
      status: this.status,
      play: this.#wantPlay,
      pos: Math.round(loading ? this.#restoreMs : this.#player.positionMs()),
      dur: Math.round(item ? this.#player.durationMs() || item.durationMs : 0),
      left: this.playlist.loop ? -1 : this.playlist.upcoming.length,
    });
  }

  handle(message) {
    let m = message;
    if (typeof m === 'string') {
      try {
        m = JSON.parse(m);
      } catch {
        return;
      }
    }
    if (!m || m.v !== VERSION) return;
    switch (m.type) {
      case 'hello':
        this.report();
        break;
      case 'load': {
        const item = parseItem(m.item);
        if (!item) {
          this.#send({ v: VERSION, type: 'rejected', key: typeof m.item?.key === 'string' ? m.item.key : null });
          return;
        }
        this.playlist.load(item);
        this.#prune();
        this.#wantPlay = m.play === true;
        this.#start(item, Number.isFinite(m.pos) ? Math.max(0, m.pos) : 0);
        break;
      }
      case 'upcoming':
        if (Array.isArray(m.items) && this.playlist.setUpcoming(m.after, m.items, m.loop)) {
          this.#prune();
          this.report();
        }
        break;
      case 'play':
        this.#wantPlay = true;
        if (this.status === 'paused') this.#player.play();
        break;
      case 'pause':
        this.#wantPlay = false;
        if (this.status !== 'loading') this.#player.pause();
        break;
      case 'seek':
        if (!Number.isFinite(m.pos) || !this.playlist.current) return;
        if (this.status === 'loading') this.#start(this.playlist.current, Math.max(0, m.pos), this.#usedAlt);
        else if (this.status === 'ended') this.#start(this.playlist.current, Math.max(0, m.pos));
        else this.#player.seek(Math.max(0, m.pos));
        break;
      case 'stop':
        this.#stop();
        break;
      case 'sleep':
        this.#setSleep(m.ms);
        break;
      case 'lyrics': {
        const key = this.lyrics.addChunk(m);
        const current = this.playlist.current;
        if (key && current && this.lyrics.get(current.key) === this.lyrics.get(key)) {
          this.#view.show(current, this.lyrics.get(key));
        }
        break;
      }
      case 'offset':
        this.lyrics.setOffset(m.key, m.ms);
        break;
      case 'tvOffset':
        this.lyrics.setTvOffset(m.ms);
        break;
    }
  }

  onPlaying(id) {
    if (!this.#isCurrent(id) || !this.playlist.current) return;
    this.#wantPlay = true;
    this.#setStatus('playing');
  }

  /** Also called when the TV remote pauses. A media element also pauses by itself when it reaches the end (`atEnd`). */
  onPaused(id, atEnd = false) {
    if (atEnd || !this.#isCurrent(id)) return;
    if (this.status === 'loading' || this.status === 'ended' || this.status === 'idle') return;
    this.#wantPlay = false;
    this.#setStatus('paused');
  }

  onBuffering() {
    if (this.status === 'playing') this.report();
  }

  onFinished(id) {
    if (!this.#isCurrent(id) || this.status === 'loading' || this.status === 'idle') return;
    this.#next();
  }

  onError(id) {
    if (!this.#isCurrent(id) || this.status === 'idle' || this.status === 'ended') return;
    const item = this.playlist.current;
    if (!item) return;
    if (item.alt && !this.#usedAlt) {
      const at = this.status === 'loading' ? this.#restoreMs : this.#player.positionMs();
      this.#start(item, at, true);
      return;
    }
    // Tell the phone first: when it is there it can fetch a new address for this song.
    this.#setStatus('error');
    if (this.playlist.upcoming.length && !this.playlist.loop && !this.#hasSender()) this.#next();
  }

  /** Whether a phone is connected. Replaced by the receiver. */
  hasSender = () => true;

  #isCurrent(id) {
    return id === String(this.#loadId);
  }

  #hasSender() {
    return this.hasSender();
  }

  #next() {
    const next = this.playlist.advance();
    if (!next) {
      this.#wantPlay = false;
      this.#setSleep(null);
      this.#setStatus('ended');
      return;
    }
    this.#prune();
    this.#start(next, 0);
  }

  #start(item, positionMs, useAlt = false) {
    const id = ++this.#loadId;
    this.#usedAlt = useAlt;
    this.#restoreMs = positionMs;
    this.#view.show(item, this.lyrics.get(item.key));
    this.#setStatus('loading');
    const request = { ...item, id: String(id), url: useAlt ? item.alt : item.url };
    this.#player.load(request, positionMs, this.#wantPlay).then(
      () => {
        if (id !== this.#loadId || this.status !== 'loading') return;
        // The phone may have pressed play or pause while the song was loading.
        if (this.#wantPlay) {
          this.#player.play();
        } else {
          this.#player.pause();
          this.#setStatus('paused');
        }
      },
      () => {
        if (id === this.#loadId && this.status === 'loading') this.onError(String(id));
      },
    );
  }

  #stop() {
    this.#loadId++;
    this.#wantPlay = false;
    this.#setSleep(null);
    this.playlist.clear();
    this.lyrics.keep([]);
    this.status = 'idle';
    this.#player.stop();
    this.#view.idle();
    this.report();
  }

  #setSleep(ms) {
    if (this.#sleep !== null) this.#clearTimer(this.#sleep);
    this.#sleep = null;
    if (!Number.isFinite(ms) || ms < 0) return;
    this.#sleep = this.#setTimer(() => {
      this.#sleep = null;
      this.#wantPlay = false;
      if (this.status !== 'loading') this.#player.pause();
    }, Math.min(ms, 0x7fffffff));
  }

  #setStatus(status) {
    this.status = status;
    if (status === 'ended') this.#view.idle();
    else this.#view.setPaused(status === 'paused');
    this.report();
  }

  #prune() {
    this.lyrics.keep([this.playlist.current, ...this.playlist.upcoming].map((i) => i.key));
  }
}
