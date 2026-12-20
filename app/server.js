// Web-Backend des Labs: liefert Oberfläche und Aufgaben aus, stellt Terminals bereit und führt Restart/Check aus.
import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { WebSocketServer } from 'ws';
import { Terminals } from './terminals.js';
import { buildCollectScript, parseCheckOutput, stripAnsi } from './check.js';

const APP = path.dirname(fileURLToPath(import.meta.url));
const ACE = path.dirname(APP);
const SCENARIOS = path.join(ACE, 'scenarios');
const STATE_FILE = '/var/log/ace/state.json'; // im Container-Dateisystem: verfällt zusammen mit /root
const PROGRESS_FILE = '/data/progress.json';
const PORT = 8088;

const readJson = (file, fallback) => { try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return fallback; } };
const writeJson = (file, value) => { fs.writeFileSync(file + '.tmp', JSON.stringify(value)); fs.renameSync(file + '.tmp', file); };

// ---------------------------------------------------------------- Aufgaben
const catalog = readJson(path.join(SCENARIOS, 'catalog.json'), []);
const scenarios = new Map();
for (const { category, items } of catalog) {
  for (const id of items) {
    const dir = path.join(SCENARIOS, id);
    const index = JSON.parse(fs.readFileSync(path.join(dir, 'index.json'), 'utf8'));
    const step = index.details.steps[0];
    scenarios.set(id, {
      id, category, dir,
      title: index.title.replace(/^CKAD( Practice)?:\s*/, '').replaceAll('`', ''),
      setup: path.join(dir, index.details.intro.courseData),
      verify: path.join(dir, step.verify),
      task: path.join(dir, step.text),
      intro: path.join(dir, index.details.intro.text),
    });
  }
}
const progress = readJson(PROGRESS_FILE, {});

// ---------------------------------------------------------------- Zustand
// phase: idle | starting | ready | error
const saved = readJson(STATE_FILE, null);
const state = saved && scenarios.has(saved.active)
  ? { active: saved.active, phase: saved.phase === 'starting' ? 'error' : saved.phase }
  : { active: null, phase: 'idle' };
let log = [];
let checking = null; // laufender Check-Prozess
const clusterReady = () => fs.existsSync('/run/ace-ready');
const publicState = () => ({ ...state, clusterReady: clusterReady(), checking: !!checking, solved: Object.keys(progress) });

const terminals = new Terminals();
const eventClients = new Set();
const broadcast = (msg) => { const s = JSON.stringify(msg); for (const ws of eventClients) ws.send(s); };
const pushState = () => { writeJson(STATE_FILE, state); broadcast({ type: 'state', state: publicState() }); };
const pushLog = (line) => { log.push(line); if (log.length > 2000) log.shift(); broadcast({ type: 'log', line }); };

if (!clusterReady()) {
  const t = setInterval(() => { if (clusterReady()) { clearInterval(t); broadcast({ type: 'state', state: publicState() }); } }, 1000);
}

const scriptEnv = { HOME: '/root', USER: 'root', LANG: 'C.UTF-8', LC_ALL: 'C.UTF-8', TERM: 'dumb', PATH: '/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin' };

/** Startet ein Skript in eigener Prozessgruppe, damit ein Timeout auch dessen Kinder beendet. */
function run(cmd, args, { timeout, onLine, env = {}, input, onSpawn }) {
  return new Promise((resolve) => {
    const child = spawn(cmd, args, { cwd: '/root', env: { ...scriptEnv, ...env }, detached: true });
    onSpawn?.(child);
    let output = '', rest = '', timedOut = false;
    const data = (chunk) => {
      output += chunk;
      if (!onLine) return;
      const lines = (rest + chunk).split('\n');
      rest = lines.pop();
      lines.forEach((l) => onLine(stripAnsi(l).replace(/\r/g, '')));
    };
    child.stdout.setEncoding('utf8').on('data', data);
    child.stderr.setEncoding('utf8').on('data', data);
    child.stdin.on('error', () => {});
    child.stdin.end(input);
    const timer = setTimeout(() => { timedOut = true; killGroup(child); }, timeout);
    const finish = (code) => { clearTimeout(timer); if (rest && onLine) onLine(stripAnsi(rest)); resolve({ code, output, timedOut }); };
    child.on('error', (e) => { output += e.message; finish(127); });
    // 'exit' statt 'close': Hintergrundprozesse dürfen die Pipes offen halten.
    child.on('exit', (code) => setTimeout(() => finish(code ?? 1), 50));
  });
}
const killGroup = (child) => { try { process.kill(-child.pid, 'SIGKILL'); } catch {} };

async function startScenario(id) {
  const sc = scenarios.get(id);
  if (checking) killGroup(checking);
  state.active = id; state.phase = 'starting'; log = [];
  terminals.closeAll();
  pushState();
  broadcast({ type: 'log-clear' });
  let ok = false;
  const reset = await run('bash', [path.join(ACE, 'bin/reset.sh')], { timeout: 180_000, onLine: pushLog });
  if (reset.code === 0) {
    pushLog('Bereite die Aufgabe vor ...');
    const setup = await run('bash', [sc.setup], { timeout: 600_000, onLine: pushLog });
    ok = setup.code === 0;
    if (!ok) pushLog(setup.timedOut ? 'Vorbereitung nach 10 Minuten abgebrochen.' : `Vorbereitung fehlgeschlagen (Exit-Code ${setup.code}).`);
  } else {
    pushLog(reset.timedOut ? 'Zurücksetzen nach 3 Minuten abgebrochen.' : 'Zurücksetzen fehlgeschlagen.');
  }
  state.phase = ok ? 'ready' : 'error';
  pushState();
}

async function checkScenario() {
  const sc = scenarios.get(state.active);
  const onSpawn = (child) => { checking = child; };
  onSpawn({ pid: 0 }); pushState();
  try {
    const trap = path.join(APP, 'errtrap.sh');
    const verify = () => run('bash', [sc.verify], { timeout: 180_000, env: { BASH_ENV: trap }, onSpawn });
    let official = await verify();
    // Viele Skripte prüfen den "ersten" Pod. Nach einem Rollout kann das ein alter sein, der gerade endet.
    if (official.code !== 0 && !official.timedOut) {
      const wait = await run('bash', [path.join(ACE, 'bin/wait-terminating.sh')], { timeout: 45_000, onSpawn });
      if (wait.code === 0 && state.phase === 'ready') official = await verify();
    }
    const result = parseCheckOutput(official.output, official.code === 0);
    // Manche Skripte enden trotz gemeldeter Fehler mit 0.
    const passed = official.code === 0 && !result.failures.length;
    if (official.timedOut) result.failures.push('Der Check hat nach 3 Minuten nicht geantwortet. Läuft dein Workload?');
    // Das Original bricht beim ersten Fehler ab. Ein zweiter Lauf sammelt die übrigen.
    if (!passed && !official.timedOut && state.phase === 'ready') {
      const script = buildCollectScript(fs.readFileSync(sc.verify, 'utf8'));
      if (script) {
        const all = await run('bash', ['-s'], { timeout: 60_000, input: script, onSpawn });
        result.more = parseCheckOutput(all.output, false).failures.filter((f) => !result.failures.includes(f));
      }
    }
    if (passed && state.phase === 'ready') { progress[sc.id] = new Date().toISOString(); writeJson(PROGRESS_FILE, progress); }
    return { passed, ...result };
  } finally { checking = null; pushState(); }
}

// ---------------------------------------------------------------- HTTP
const VENDOR = {
  'xterm.js': '@xterm/xterm/lib/xterm.mjs', 'xterm.css': '@xterm/xterm/css/xterm.css',
  'addon-fit.js': '@xterm/addon-fit/lib/addon-fit.mjs', 'addon-webgl.js': '@xterm/addon-webgl/lib/addon-webgl.mjs',
  'addon-search.js': '@xterm/addon-search/lib/addon-search.mjs', 'addon-web-links.js': '@xterm/addon-web-links/lib/addon-web-links.mjs',
  'addon-unicode11.js': '@xterm/addon-unicode11/lib/addon-unicode11.mjs', 'addon-clipboard.js': '@xterm/addon-clipboard/lib/addon-clipboard.mjs',
  'marked.js': 'marked/lib/marked.esm.js', 'purify.js': 'dompurify/dist/purify.es.mjs',
};
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.svg': 'image/svg+xml', '.webmanifest': 'application/manifest+json' };

function sendFile(res, file) {
  fs.readFile(file, (err, data) => {
    if (err) return send(res, 404, { error: 'Nicht gefunden' });
    res.writeHead(200, { 'Content-Type': `${TYPES[path.extname(file)] ?? TYPES['.js']}; charset=utf-8`, 'Cache-Control': 'no-cache' });
    res.end(data);
  });
}
const send = (res, code, body) => { res.writeHead(code, { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' }); res.end(JSON.stringify(body)); };

/**
 * Hinter dieser Seite liegt eine Root-Shell. Fremde Webseiten dürfen sie weder per WebSocket/POST
 * (Origin) noch per DNS-Rebinding (Host) erreichen.
 */
function trusted(req) {
  const host = req.headers.host ?? '';
  if (!/^(localhost|127\.0\.0\.1|\[::1\])(:\d+)?$/.test(host)) return false;
  const origin = req.headers.origin;
  return !origin || origin === `http://${host}`;
}

const server = http.createServer(async (req, res) => {
  try {
    if (!trusted(req)) return send(res, 403, { error: 'Zugriff nur über localhost' });
    const { pathname } = new URL(req.url, 'http://localhost');
    const route = `${req.method} ${pathname}`;
    let m;
    if (route === 'GET /api/health') return send(res, clusterReady() ? 200 : 503, { ready: clusterReady() });
    if (route === 'GET /api/scenarios') return send(res, 200, [...scenarios.values()].map(({ id, title, category }) => ({ id, title, category })));
    if (route === 'GET /api/state') return send(res, 200, publicState());
    if ((m = pathname.match(/^\/api\/scenarios\/([\w.-]+)$/)) && req.method === 'GET') {
      const sc = scenarios.get(m[1]);
      if (!sc) return send(res, 404, { error: 'Unbekannte Aufgabe' });
      return send(res, 200, { id: sc.id, title: sc.title, category: sc.category, task: fs.readFileSync(sc.task, 'utf8'), intro: fs.readFileSync(sc.intro, 'utf8') });
    }
    if ((m = pathname.match(/^\/api\/scenarios\/([\w.-]+)\/start$/)) && req.method === 'POST') {
      if (!scenarios.has(m[1])) return send(res, 404, { error: 'Unbekannte Aufgabe' });
      if (!clusterReady()) return send(res, 409, { error: 'Der Cluster startet noch.' });
      if (state.phase === 'starting') return send(res, 409, { error: 'Es wird gerade schon eine Aufgabe vorbereitet.' });
      startScenario(m[1]).catch((e) => { console.error(e); state.phase = 'error'; pushState(); });
      return send(res, 202, publicState());
    }
    if (route === 'POST /api/check') {
      if (state.phase !== 'ready') return send(res, 409, { error: 'Es ist keine Aufgabe bereit.' });
      if (checking) return send(res, 409, { error: 'Der Check läuft bereits.' });
      return send(res, 200, await checkScenario());
    }
    if (pathname.startsWith('/api/')) return send(res, 404, { error: 'Nicht gefunden' });
    if (req.method !== 'GET') return send(res, 405, { error: 'Methode nicht erlaubt' });
    if (pathname.startsWith('/vendor/')) {
      const file = VENDOR[pathname.slice(8)];
      return file ? sendFile(res, path.join(APP, 'node_modules', file)) : send(res, 404, { error: 'Nicht gefunden' });
    }
    const file = path.join(APP, 'public', path.normalize(pathname === '/' ? '/index.html' : pathname));
    return sendFile(res, file);
  } catch (e) {
    console.error(e);
    if (!res.headersSent) send(res, 500, { error: 'Interner Fehler' });
  }
});

const wss = new WebSocketServer({ noServer: true, maxPayload: 8 << 20 });
server.on('upgrade', (req, socket, head) => {
  const url = new URL(req.url, 'http://localhost');
  if (!trusted(req) || !req.headers.origin) return socket.end('HTTP/1.1 403 Forbidden\r\n\r\n');
  wss.handleUpgrade(req, socket, head, (ws) => {
    ws.on('error', () => {});
    ws.alive = true;
    ws.on('pong', () => { ws.alive = true; });
    if (url.pathname === '/ws/events') {
      eventClients.add(ws);
      ws.on('close', () => eventClients.delete(ws));
      ws.send(JSON.stringify({ type: 'state', state: publicState() }));
      ws.send(JSON.stringify({ type: 'log-all', lines: log }));
    } else if (url.pathname === '/ws/term') {
      if (state.phase === 'starting') return ws.close(4001, 'starting');
      terminals.attach(ws, url.searchParams.get('id') ?? '1', +url.searchParams.get('cols'), +url.searchParams.get('rows'));
    } else ws.close();
  });
});
setInterval(() => { for (const ws of wss.clients) { if (!ws.alive) { ws.terminate(); continue; } ws.alive = false; ws.ping(); } }, 30_000);

server.listen(PORT, () => console.log(`Ace-CKAD läuft auf Port ${PORT}`));
