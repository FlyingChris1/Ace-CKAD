// PTY-Sitzungen. Sie überleben ein Neuladen der Seite: Ein kopfloses xterm führt den Bildschirm mit
// und liefert ihn beim Wiederverbinden als Snapshot aus.
import pty from 'node-pty';
import headless from '@xterm/headless';
import serialize from '@xterm/addon-serialize';

const MAX_TERMINALS = 8;
const HIGH_WATER = 1 << 20; // ab so viel ungesendeten Bytes wird die Shell gebremst (z. B. bei `yes`)
const clamp = (n, min, max, dflt) => (Number.isFinite(n) && n > 0 ? Math.min(max, Math.max(min, Math.floor(n))) : dflt);

export class Terminals {
  #sessions = new Map();

  attach(ws, id, cols, rows) {
    if (!/^\d{1,4}$/.test(id)) return ws.close(4002, 'id');
    cols = clamp(cols, 2, 500, 80); rows = clamp(rows, 2, 300, 24);
    let s = this.#sessions.get(id);
    if (!s) {
      if (this.#sessions.size >= MAX_TERMINALS) return ws.close(4003, 'limit');
      s = this.#create(id, cols, rows);
    }
    // Erst wenn alles Bisherige verarbeitet ist, stimmen Snapshot und Folgedaten lückenlos überein.
    s.screen.write('', () => {
      if (ws.readyState !== ws.OPEN) return;
      const snap = s.snapshot.serialize();
      if (snap) ws.send(snap);
      s.clients.add(ws);
      if (s.exited) return ws.close(4000, 'exit');
      this.#resize(s, cols, rows);
    });
    ws.on('message', (raw) => {
      let m; try { m = JSON.parse(raw); } catch { return; }
      if (s.exited) return;
      if (m.t === 'i' && typeof m.d === 'string') s.pty.write(m.d);
      else if (m.t === 'b' && typeof m.d === 'string') s.pty.write(Buffer.from(m.d, 'binary'));
      else if (m.t === 'r') this.#resize(s, clamp(m.c, 2, 500, 80), clamp(m.r, 2, 300, 24));
      else if (m.t === 'close') this.#kill(s);
    });
    ws.on('close', () => s.clients.delete(ws));
  }

  #resize(s, cols, rows) {
    if (s.exited || (s.pty.cols === cols && s.pty.rows === rows)) return;
    s.pty.resize(cols, rows); s.screen.resize(cols, rows);
  }

  #create(id, cols, rows) {
    const proc = pty.spawn('/bin/bash', ['-l'], {
      name: 'xterm-256color', cols, rows, cwd: '/root',
      env: {
        HOME: '/root', USER: 'root', LOGNAME: 'root', SHELL: '/bin/bash', LANG: 'C.UTF-8', LC_ALL: 'C.UTF-8', COLORTERM: 'truecolor',
        PATH: '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin', ACE_LAB_SHELL: '1',
      },
    });
    const screen = new headless.Terminal({ cols, rows, scrollback: 10_000, allowProposedApi: true });
    const snapshot = new serialize.SerializeAddon();
    screen.loadAddon(snapshot);
    const s = { id, pty: proc, screen, snapshot, clients: new Set(), exited: false, paused: false };
    proc.onData((d) => {
      screen.write(d);
      for (const ws of s.clients) ws.send(d);
      if (!s.paused && this.#backlog(s) > HIGH_WATER) {
        s.paused = true; proc.pause();
        const t = setInterval(() => {
          if (this.#backlog(s) < HIGH_WATER / 4) { clearInterval(t); s.paused = false; if (!s.exited) proc.resume(); }
        }, 20);
      }
    });
    proc.onExit(() => {
      s.exited = true;
      if (this.#sessions.get(id) === s) this.#sessions.delete(id);
      for (const ws of s.clients) ws.close(4000, 'exit');
    });
    this.#sessions.set(id, s);
    return s;
  }

  #backlog(s) { let n = 0; for (const ws of s.clients) n = Math.max(n, ws.bufferedAmount); return n; }
  #kill(s) { this.#sessions.delete(s.id); try { s.pty.kill('SIGHUP'); } catch {} }
  closeAll() {
    for (const s of this.#sessions.values()) { for (const ws of s.clients) ws.close(4001, 'reset'); this.#kill(s); }
  }
}
