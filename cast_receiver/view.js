// Draws the TV screen. Everything received is written as text, never as HTML.
import { activeLine, isRtl, wordProgress } from './protocol.js?v=2';

const $ = (id) => document.getElementById(id);

export class View {
  #els = { lines: $('lines'), art: $('art'), title: $('title'), artist: $('artist'), credit: $('credit') };
  #doc = null;
  #rows = [];
  #active = -1;

  /** `positionMs` gives the song position including every timing adjustment. */
  start(positionMs) {
    const frame = () => {
      if (this.#rows.length) this.#update(positionMs());
      requestAnimationFrame(frame);
    };
    requestAnimationFrame(frame);
    addEventListener('resize', () => this.#place());
  }

  idle() {
    document.body.dataset.view = 'idle';
    this.setPaused(false);
    this.#setLyrics(null);
  }

  setPaused(paused) {
    document.body.classList.toggle('paused', paused);
  }

  show(item, doc) {
    this.#els.title.textContent = item.title;
    this.#els.artist.textContent = item.artist;
    if (item.art) this.#els.art.src = item.art;
    else this.#els.art.removeAttribute('src');
    this.#setLyrics(doc);
    document.body.dataset.view = this.#rows.length ? 'lyrics' : 'song';
  }

  #setLyrics(doc) {
    this.#doc = doc;
    this.#active = -1;
    this.#rows = [];
    this.#els.lines.textContent = '';
    this.#els.lines.style.transform = '';
    const synced = doc && doc.sync !== 'none';
    this.#els.credit.textContent = synced ? [doc.source, doc.submitter, doc.link].filter(Boolean).join(' / ') : '';
    if (!synced) return;
    for (const line of doc.lines) {
      const el = document.createElement('div');
      el.className = 'line';
      if (isRtl(line.text)) el.dir = 'rtl';
      const words = [];
      if (doc.sync === 'word' && line.words.length) {
        el.classList.add('word');
        for (const word of line.words) {
          const span = document.createElement('span');
          span.className = 'w';
          span.textContent = word.text;
          el.append(span);
          words.push({ el: span, word });
        }
      } else {
        el.textContent = line.text || '♪';
      }
      this.#els.lines.append(el);
      this.#rows.push({ el, words });
    }
    this.#place();
  }

  #update(ms) {
    const index = activeLine(this.#doc.lines, ms);
    if (index !== this.#active) {
      this.#rows[this.#active]?.el.classList.remove('on');
      this.#active = index;
      this.#rows[index]?.el.classList.add('on');
      this.#place();
    }
    for (const { el, word } of this.#rows[index]?.words ?? []) {
      const p = wordProgress(word, ms);
      el.classList.toggle('done', p >= 1);
      el.classList.toggle('now', p > 0 && p < 1);
      if (p > 0 && p < 1) el.style.setProperty('--p', `${(p * 100).toFixed(1)}%`);
    }
  }

  #place() {
    const row = this.#rows[Math.max(this.#active, 0)];
    if (!row) return;
    const box = this.#els.lines.parentElement.clientHeight;
    const y = box * 0.42 - (row.el.offsetTop + row.el.offsetHeight / 2);
    this.#els.lines.style.transform = `translate3d(0,${Math.round(y)}px,0)`;
  }
}
