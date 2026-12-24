// Prüft jede Aufgabe gegen das laufende Lab: Restart -> Check muss scheitern -> Musterlösung -> Check muss bestehen.
// Mit --variants stattdessen: andere richtige und bewusst falsche Lösungen aus variants.mjs.
// Aufruf: node tests/run.mjs [--variants] [Aufgabe ...]      Setzt dabei die gerade aktive Aufgabe zurück!
import { spawn } from 'node:child_process';
import { solutionBlocks } from './blocks.mjs';
import solutions from './solutions.mjs';
import variants from './variants.mjs';

const BASE = `http://localhost:${process.env.ACE_PORT ?? 8088}`;
const api = async (path, method = 'GET') => {
  const r = await fetch(BASE + path, { method, signal: AbortSignal.timeout(280_000) });
  const body = await r.json();
  if (!r.ok) throw new Error(body.error);
  return body;
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const seconds = (t) => Math.round((Date.now() - t) / 1000) + 's';

function script(id, text = solutions[id]) {
  const blocks = solutionBlocks(id);
  return 'export HOME=/root; cd /root; k(){ kubectl "$@"; }; ssh(){ command ssh -n "$@"; }; f(){ kubectl replace --force --grace-period=1 -f -; }\n' + text.replace(/\{\{(\d+)\}\}/g, (_, n) => {
    const { lang, code } = blocks[n];
    return lang.startsWith('y') ? `kubectl apply -f - <<'ACE_YAML'\n${code}\nACE_YAML` : code;
  });
}
const solve = (input) => new Promise((resolve) => {
  const p = spawn('docker', ['exec', '-i', process.env.ACE_CONTAINER ?? 'ace-ckad-controlplane-1', 'bash'], { timeout: 400_000 });
  let out = '';
  for (const stream of [p.stdout, p.stderr]) stream.on('data', (d) => { out += d; });
  p.on('close', () => resolve(out));
  p.stdin.end(input);
});
async function restart(id) {
  await api(`/api/scenarios/${id}/start`, 'POST');
  let s;
  do { await sleep(500); s = await api('/api/state'); } while (s.phase === 'starting');
  if (s.phase !== 'ready') throw new Error('Setup fehlgeschlagen');
}
async function test(id) {
  const t = Date.now();
  await restart(id);
  const setup = seconds(t);
  const before = await api('/api/check', 'POST');
  if (before.passed) return 'Check besteht schon ohne Lösung';
  const output = await solve(script(id));
  let after;
  const limit = Date.now() + 120_000;
  do { after = await api('/api/check', 'POST'); if (!after.passed) await sleep(3000); } while (!after.passed && Date.now() < limit);
  if (!after.passed) return `Lösung nicht akzeptiert: ${JSON.stringify(after.failures)}\n   Ausgabe der Lösung: ${output.slice(-700)}`;
  console.log(`OK   ${id} (Setup ${setup}, gesamt ${seconds(t)}) | vorher: ${before.failures[0].split('\n')[0]}${before.more?.length ? ` [+${before.more.length}]` : ''}`);
}

async function testVariants(id) {
  await restart(id);
  const problems = [];
  for (const [name, expected, text] of variants[id]) {
    const output = await solve(script(id, text));
    let result = await api('/api/check', 'POST');
    if (expected === null && !result.passed) { await sleep(5000); result = await api('/api/check', 'POST'); }
    const messages = [...(result.failures ?? []), ...(result.more ?? [])].join('\n');
    const good = expected === null ? result.passed : !result.passed && messages.includes(expected);
    if (!good) problems.push(`${name}: ${result.passed ? 'fälschlich bestanden' : messages}\n   Ausgabe: ${output.slice(-500)}`);
    else console.log(`OK   ${id} | ${expected === null ? 'richtig' : 'falsch '} | ${name}${expected === null ? '' : ' -> ' + messages.split('\n')[0]}`);
  }
  return problems.join('\n   ');
}

const args = process.argv.slice(2);
const useVariants = args[0] === '--variants' && !!args.shift();
const ids = args.length ? args : Object.keys(useVariants ? variants : solutions);
let failed = 0;
for (const id of ids) {
  let problem;
  try { problem = await (useVariants ? testVariants : test)(id); } catch (e) { problem = `${e.message} ${e.cause?.message ?? ""}`; }
  if (problem) { failed++; console.log(`FAIL ${id}: ${problem}`); }
}
console.log(`ENDE ${ids.length - failed}/${ids.length} bestanden`);
process.exit(failed ? 1 : 0);
