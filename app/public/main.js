import { marked } from '/vendor/marked.js';
import DOMPurify from '/vendor/purify.js';
import { Shell, wsUrl } from '/terminal.js';

const $ = (id) => document.getElementById(id);
const el = (tag, props = {}, ...children) => { const e = Object.assign(document.createElement(tag), props); e.append(...children); return e; };
const api = async (path, method = 'GET') => {
  const res = await fetch(path, { method });
  const body = await res.json();
  if (!res.ok) throw new Error(body.error ?? `HTTP ${res.status}`);
  return body;
};

let list = [];
let state = { active: null, phase: 'idle', solved: [], clusterReady: false, checking: false };
let connected = false, firstState = true;
let view = 'overview', shown = null, notice = '', noticeTimer;

// ---------------------------------------------------------------- Terminals
let shells = [], current = null, fontSize = +localStorage.fontSize || 15;
const saveTabs = () => { sessionStorage.tabs = JSON.stringify(shells.map((s) => s.id)); };

function addShell(id) {
  const used = shells.map((s) => s.id);
  if (used.length >= 8) return;
  if (id == null) { id = 1; while (used.includes(id)) id++; }
  const onExit = (s) => { removeShell(s); if (!shells.length) addShell(); };
  const shell = new Shell(id, $('terms'), { fontSize, onFind: openFind, onExit });
  shells.push(shell);
  saveTabs();
  select(shell);
}
function removeShell(shell, kill) {
  shell.dispose(kill);
  shells = shells.filter((s) => s !== shell);
  saveTabs();
  if (current === shell) current = null;
  if (shells.length) select(current ?? shells.at(-1)); else renderTabs();
}
function select(shell) {
  current = shell;
  shells.forEach((s) => s.show(s === shell));
  renderTabs();
}
function renderTabs() {
  $('tablist').replaceChildren(...shells.map((s) => {
    const tab = el('div', { className: 'tab' + (s === current ? ' on' : '') },
      el('button', { textContent: `Terminal ${s.id}`, role: 'tab', ariaSelected: String(s === current), onclick: () => select(s) }));
    if (shells.length > 1) tab.append(el('button', { className: 'x', textContent: '×', title: 'Terminal schließen', onclick: () => removeShell(s, true) }));
    return tab;
  }));
}
function closeShells() { shells.forEach((s) => s.dispose()); shells = []; current = null; renderTabs(); }
function openShells() {
  if (shells.length) return;
  let ids = [];
  try { ids = JSON.parse(sessionStorage.tabs ?? '[]'); } catch { /* ungültig: Standard */ }
  (ids.length ? ids : [1]).forEach((id) => addShell(id));
}
function zoom(d) {
  fontSize = Math.min(30, Math.max(9, fontSize + d));
  localStorage.fontSize = fontSize;
  shells.forEach((s) => s.setFont(fontSize));
  current?.term.focus();
}
$('newtab').onclick = () => addShell();
$('zoomin').onclick = () => zoom(1);
$('zoomout').onclick = () => zoom(-1);

function openFind() { $('find').hidden = false; $('findtext').focus(); $('findtext').select(); }
$('find').onsubmit = (e) => { e.preventDefault(); current?.search.findNext($('findtext').value); };
$('findprev').onclick = () => current?.search.findPrevious($('findtext').value);
$('findtext').onkeydown = (e) => { if (e.key === 'Escape') { $('find').hidden = true; current?.term.focus(); } };

$('full').onclick = async () => {
  if (document.fullscreenElement) return document.exitFullscreen();
  await document.documentElement.requestFullscreen();
  // Nur so geben Chrome und Edge reservierte Kürzel wie Strg+W an die Seite weiter.
  await navigator.keyboard?.lock?.().catch(() => {});
  current?.term.focus();
};
document.addEventListener('fullscreenchange', () => {
  $('full').textContent = document.fullscreenElement ? 'Vollbild beenden' : 'Vollbild';
  if (!document.fullscreenElement) navigator.keyboard?.unlock?.();
});
// Schützt vor dem versehentlichen Schließen mit Strg+W.
window.addEventListener('beforeunload', (e) => { if (view === 'lab' && shells.length) e.preventDefault(); });

// ---------------------------------------------------------------- Ansicht
const titleOf = (id) => list.find((s) => s.id === id)?.title ?? id;

function renderOverview() {
  const q = $('search').value.trim().toLowerCase();
  const solved = new Set(state.solved);
  $('progress').textContent = `${list.filter((s) => solved.has(s.id)).length} von ${list.length} gelöst`;
  const groups = Map.groupBy(list.filter((s) => `${s.title} ${s.id} ${s.category}`.toLowerCase().includes(q)), (s) => s.category);
  $('list').replaceChildren(...[...groups].map(([category, items]) => el('section', {},
    el('h2', { textContent: category }),
    el('ul', {}, ...items.map((s) => {
      const b = el('button', { onclick: () => choose(s.id) }, s.title);
      if (s.id === state.active) b.append(el('span', { className: 'tag run', textContent: 'aktiv' }));
      else if (solved.has(s.id)) b.append(el('span', { className: 'tag ok', textContent: '✓ gelöst' }));
      return el('li', {}, b);
    })))));
  if (!groups.size && list.length) $('list').replaceChildren(el('p', { textContent: 'Keine Aufgabe gefunden.' }));
}
function renderPicker() {
  const groups = Map.groupBy(list, (s) => s.category);
  $('picker').replaceChildren(el('option', { value: '', textContent: 'Aufgabe wählen …' }),
    ...[...groups].map(([label, items]) => el('optgroup', { label }, ...items.map((s) =>
      el('option', { value: s.id, textContent: (state.solved.includes(s.id) ? '✓ ' : '') + s.title })))));
}
function setView(v) {
  view = v;
  $('overview').hidden = v !== 'overview';
  $('lab').hidden = v !== 'lab';
  render();
}
function statusText() {
  if (!connected) return 'Keine Verbindung zum Lab';
  if (notice) return notice;
  if (!state.clusterReady) return 'Cluster startet …';
  return { starting: 'Aufgabe wird vorbereitet …', error: 'Vorbereitung fehlgeschlagen' }[state.phase] ?? '';
}
function render() {
  const { phase, active, checking } = state, lab = view === 'lab';
  $('picker').value = lab ? active ?? '' : '';
  $('actions').hidden = !lab;
  $('restart').disabled = !connected || phase === 'starting' || checking;
  $('check').disabled = !connected || phase !== 'ready' || checking;
  $('check').textContent = checking ? 'Prüfe …' : 'Check';
  $('status').textContent = statusText();
  $('status').classList.toggle('error', !connected || !!notice || phase === 'error');
  $('prepare').hidden = phase !== 'starting' && phase !== 'error';
  $('preparetitle').textContent = phase === 'error'
    ? 'Die Vorbereitung ist fehlgeschlagen. Mit „Restart“ kannst du es erneut versuchen.'
    : 'Die Aufgabe wird vorbereitet. Beim ersten Mal dauert es länger, weil Images geladen werden.';
  if (phase === 'ready' && lab) openShells();
  renderOverview();
}
function note(text) {
  notice = text;
  clearTimeout(noticeTimer);
  noticeTimer = setTimeout(() => { notice = ''; render(); }, 6000);
  render();
}

async function copyText(text, button) {
  await navigator.clipboard.writeText(text);
  if (!button) return;
  button.textContent = 'Kopiert';
  setTimeout(() => { button.textContent = 'Kopieren'; }, 1200);
}
async function showTask(id) {
  if (shown === id) return;
  shown = id;
  $('result').hidden = true;
  $('text').replaceChildren();
  const s = await api(`/api/scenarios/${id}`);
  if (shown !== id) return;
  document.title = `${s.title} · Ace-CKAD`;
  $('text').innerHTML = DOMPurify.sanitize(marked.parse(s.task));
  $('text').querySelectorAll('a').forEach((a) => { a.target = '_blank'; a.rel = 'noopener'; });
  $('text').querySelectorAll('pre').forEach((pre) => {
    const code = pre.textContent.replace(/\n$/, '');
    const b = el('button', { textContent: 'Kopieren', type: 'button' });
    b.onclick = () => copyText(code, b);
    pre.append(b);
  });
  $('text').querySelectorAll(':not(pre) > code').forEach((c) => { c.title = 'Klicken zum Kopieren'; c.onclick = () => copyText(c.textContent); });
  $('task').scrollTop = 0;
}

function ask(text, yes) {
  $('confirmtext').textContent = text;
  $('confirmyes').textContent = yes;
  $('confirm').returnValue = 'no';
  $('confirm').showModal();
  return new Promise((resolve) => { $('confirm').onclose = () => resolve($('confirm').returnValue === 'yes'); });
}
async function choose(id) {
  if (id === state.active) { await showTask(id); return setView('lab'); }
  if (state.phase === 'starting') return note('Es wird gerade noch eine Aufgabe vorbereitet.');
  if (state.phase === 'ready' && !await ask(`„${titleOf(state.active)}“ ist noch aktiv. Beim Wechsel wird der Cluster zurückgesetzt und dein Stand geht verloren.`, 'Aufgabe wechseln')) return render();
  await start(id);
}
async function start(id) {
  try {
    await api(`/api/scenarios/${id}/start`, 'POST');
    sessionStorage.removeItem('tabs');
    await showTask(id);
    setView('lab');
  } catch (e) { note(e.message); }
}

function showResult(r) {
  const box = $('result');
  const items = (className, texts) => el('ul', {}, ...texts.map((textContent) => el('li', { className, textContent })));
  box.className = r.passed ? 'pass' : 'fail';
  box.replaceChildren(el('h2', { textContent: r.passed ? 'Alles richtig, Aufgabe gelöst!' : 'Noch nicht richtig' }));
  if (!r.passed) {
    box.append(items('bad', r.failures));
    if (r.more?.length) box.append(el('h3', { textContent: 'Außerdem aufgefallen (kann eine Folge davon sein)' }), items('bad', r.more));
  }
  if (r.passes.length) box.append(el('h3', { textContent: 'Das stimmt' }), items('good', r.passes));
  if (r.output) box.append(el('details', {}, el('summary', { textContent: 'Ausgabe des Prüfskripts' }), el('pre', { className: 'log', textContent: r.output })));
  box.hidden = false;
  $('task').scrollTop = 0;
}

$('home').onclick = () => setView('overview');
$('search').oninput = renderOverview;
$('picker').onchange = (e) => { if (e.target.value) choose(e.target.value); else setView('overview'); };
$('restart').onclick = async () => {
  if (state.phase === 'ready' && !await ask('Die Aufgabe wird in die Ausgangslage zurückgesetzt. Alles, was du bisher gemacht hast, geht verloren.', 'Zurücksetzen')) return;
  start(state.active);
};
$('check').onclick = async () => {
  const id = state.active;
  $('result').hidden = true;
  try {
    const r = await api('/api/check', 'POST');
    if (state.active === id && state.phase === 'ready') showResult(r);
  } catch (e) { note(e.message); }
  current?.term.focus();
};

// ---------------------------------------------------------------- Teiler zwischen Aufgabe und Terminal
const divider = $('divider');
function setSplit(pct) {
  pct = Math.min(75, Math.max(20, pct));
  $('lab').style.setProperty('--split', pct + '%');
  localStorage.split = pct;
}
if (localStorage.split) setSplit(+localStorage.split);
divider.onpointerdown = (e) => { divider.setPointerCapture(e.pointerId); divider.classList.add('drag'); };
divider.onpointermove = (e) => { if (divider.classList.contains('drag')) setSplit(e.clientX / innerWidth * 100); };
divider.onpointerup = divider.onpointercancel = () => divider.classList.remove('drag');
divider.onkeydown = (e) => { const d = { ArrowLeft: -2, ArrowRight: 2 }[e.key]; if (d) setSplit((+localStorage.split || 42) + d); };

// ---------------------------------------------------------------- Live-Verbindung
function appendLog(lines) {
  $('log').append(lines.map((l) => l + '\n').join(''));
  $('log').scrollTop = $('log').scrollHeight;
}
async function onState(next) {
  const solvedChanged = next.solved.length !== state.solved.length;
  state = next;
  if (state.phase === 'starting') { closeShells(); $('result').hidden = true; }
  if (solvedChanged) renderPicker();
  const open = firstState && state.active;
  firstState = false;
  if (open) view = 'lab';
  if (view === 'lab' && state.active) await showTask(state.active);
  if (open) setView('lab'); else render();
}
function connect() {
  const ws = new WebSocket(wsUrl('/ws/events'));
  ws.onopen = () => { connected = true; render(); };
  ws.onclose = () => { connected = false; render(); setTimeout(connect, 1500); };
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.type === 'state') onState(m.state);
    else if (m.type === 'log') appendLog([m.line]);
    else { $('log').textContent = ''; appendLog(m.lines ?? []); } // log-clear, log-all
  };
}

list = await api('/api/scenarios');
renderPicker();
connect();
