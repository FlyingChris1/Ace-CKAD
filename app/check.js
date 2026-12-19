// Übersetzt die Ausgabe der verify.sh-Skripte in strukturiertes Feedback.
export const stripAnsi = (s) => s.replace(/\x1b\[[0-9;?]*[A-Za-z]/g, '');

const FAIL = /^\s*(?:❌|✗|\[FAIL\]|FAIL:|ERROR:|\[ERROR\])\s*/i;
const PASS = /^\s*(?:✅|✓|✔|\[PASS\]|PASS:|\[OK\])\s*/i;
const TRAP = /^ACE_ERR (\d+) /;

export function parseCheckOutput(raw, exitedOk) {
  const passes = [], failures = [];
  let trapped = null, context = null;
  const lines = stripAnsi(raw).replace(/\r/g, '').split('\n');
  for (const line of lines) {
    if (TRAP.test(line)) { trapped = line.replace(TRAP, ''); context = null; continue; }
    if (FAIL.test(line)) { failures.push(line.replace(FAIL, '').trim()); context = failures; continue; }
    if (PASS.test(line)) { passes.push(line.replace(PASS, '').trim()); context = null; continue; }
    // Eingerückte Folgezeilen gehören zur Fehlermeldung darüber.
    if (context && /^\s{2,}\S/.test(line)) context[context.length - 1] += '\n' + line.trim();
    else context = null;
  }
  const uniq = (a) => [...new Set(a.filter(Boolean))];
  if (!exitedOk && !failures.length) {
    // Skript ist ohne eigene Meldung gestorben (set -e), meist weil eine Ressource fehlt.
    const k8s = lines.find((l) => /Error from server|error:/i.test(l));
    const last = lines.findLast((l) => l.trim() && !TRAP.test(l))?.trim();
    failures.push(k8s?.trim() || (trapped ? `Dieser Prüfbefehl ist fehlgeschlagen: ${trapped}` : last)
      || 'Der Check ist fehlgeschlagen, ohne einen Grund zu nennen.');
  }
  return { passes: uniq(passes), failures: uniq(failures), output: clean(lines) };
}
const clean = (lines) => lines.filter((l) => !TRAP.test(l)).join('\n').trim();

/** Variante des Prüfskripts, deren fail() nicht abbricht, sodass alle Abweichungen gemeldet werden. */
export function buildCollectScript(src) {
  const re = /^(\s*fail\s*\(\)\s*\{.*?)exit 1;?\s*\}/m;
  if (!re.test(src)) return null;
  // return 0, damit `cmd || fail ...` unter set -e weiterläuft
  return 'trap "" PIPE\n' + src.replace(re, '$1return 0; }').replace(/^set -[euo]+.*$/m, 'set +eu');
}
