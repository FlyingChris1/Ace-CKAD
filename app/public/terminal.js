import { Terminal } from '/vendor/xterm.js';
import { FitAddon } from '/vendor/addon-fit.js';
import { WebglAddon } from '/vendor/addon-webgl.js';
import { SearchAddon } from '/vendor/addon-search.js';
import { WebLinksAddon } from '/vendor/addon-web-links.js';
import { Unicode11Addon } from '/vendor/addon-unicode11.js';
import { ClipboardAddon } from '/vendor/addon-clipboard.js';

export const wsUrl = (p) => `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}${p}`;

/** Ein Terminal-Tab: xterm.js, verbunden mit einer echten Bash auf controlplane. */
export class Shell {
  constructor(id, parent, { fontSize, onExit, onFind }) {
    this.id = id;
    this.onExit = onExit;
    this.el = document.createElement('div');
    this.el.className = 'term';
    parent.append(this.el);
    const term = this.term = new Terminal({
      fontSize, fontFamily: '"Cascadia Mono", Consolas, "DejaVu Sans Mono", Menlo, monospace',
      cursorBlink: true, scrollback: 10000, allowProposedApi: true, macOptionIsMeta: true,
      theme: { background: '#0c0f14', foreground: '#dde3ec', cursor: '#dde3ec', selectionBackground: '#3b5f9a', brightBlack: '#6b7789' },
    });
    this.fitAddon = new FitAddon();
    this.search = new SearchAddon();
    for (const addon of [this.fitAddon, this.search, new WebLinksAddon(), new Unicode11Addon(), new ClipboardAddon()]) term.loadAddon(addon);
    term.unicode.activeVersion = '11';
    term.open(this.el);
    try {
      const gl = new WebglAddon();
      gl.onContextLoss(() => gl.dispose());
      term.loadAddon(gl);
    } catch { /* ohne WebGL zeichnet xterm über das DOM */ }

    term.attachCustomKeyEventHandler((e) => {
      if (e.type !== 'keydown') return true;
      const key = e.key.toLowerCase();
      if (e.ctrlKey && e.shiftKey && !e.altKey && key === 'c') { e.preventDefault(); this.copy(); return false; }
      if (e.ctrlKey && e.shiftKey && !e.altKey && key === 'f') { e.preventDefault(); onFind(); return false; }
      if (e.ctrlKey && !e.shiftKey && e.key === 'Insert') { e.preventDefault(); this.copy(); return false; }
      // Strg+Shift+V und Shift+Einfg löst der Browser selbst als Einfügen aus.
      if ((e.ctrlKey && e.shiftKey && key === 'v') || (e.shiftKey && e.key === 'Insert')) return false;
      // AltGr meldet Windows als Strg+Alt. Diese Zeichen (@, |, \, {, }) muss xterm normal verarbeiten.
      if (e.getModifierState('AltGraph')) return true;
      // Alles andere gehört der Shell, nicht dem Browser (Strg+R, Strg+L, F-Tasten ...).
      if (e.ctrlKey || e.altKey || /^F\d+$/.test(e.key)) e.preventDefault();
      return true;
    });
    term.onData((d) => this.send({ t: 'i', d }));
    term.onBinary((d) => this.send({ t: 'b', d }));
    term.onResize(({ cols, rows }) => this.send({ t: 'r', c: cols, r: rows }));
    this.observer = new ResizeObserver(() => this.fit());
    this.observer.observe(this.el);
    this.fit();
    this.connect();
  }

  copy() {
    const s = this.term.getSelection();
    if (s) navigator.clipboard.writeText(s);
  }

  send(msg) {
    if (this.ws?.readyState === WebSocket.OPEN) this.ws.send(JSON.stringify(msg));
  }

  fit() {
    if (this.el.clientWidth > 40 && this.el.clientHeight > 20) this.fitAddon.fit();
  }

  connect() {
    const ws = this.ws = new WebSocket(wsUrl(`/ws/term?id=${this.id}&cols=${this.term.cols}&rows=${this.term.rows}`));
    ws.onopen = () => this.term.reset();
    ws.onmessage = (e) => this.term.write(e.data);
    ws.onclose = (e) => {
      if (this.disposed || e.code === 4001) return;
      if (e.code === 4000) return this.onExit(this);
      if (e.code === 4003) return this.term.write('\r\nMehr als 8 Terminals gleichzeitig sind nicht möglich.\r\n');
      this.retry = setTimeout(() => this.connect(), 1000);
    };
  }

  show(on) {
    this.el.classList.toggle('on', on);
    if (on) { this.fit(); this.term.focus(); }
  }

  setFont(size) {
    this.term.options.fontSize = size;
    this.fit();
  }

  dispose(kill) {
    if (kill) this.send({ t: 'close' });
    this.disposed = true;
    clearTimeout(this.retry);
    this.observer.disconnect();
    this.ws.close();
    this.term.dispose();
    this.el.remove();
  }
}
