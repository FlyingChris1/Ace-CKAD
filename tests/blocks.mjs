// Liefert die Codeblöcke aus dem Lösungsteil einer Aufgabe.
import fs from 'node:fs';
export function solutionBlocks(id) {
  const dir = new URL(`../scenarios/${id}/`, import.meta.url);
  const index = JSON.parse(fs.readFileSync(new URL('index.json', dir), 'utf8'));
  const md = fs.readFileSync(new URL(index.details.steps[0].text, dir), 'utf8').replace(/\r/g, '');
  const part = md.slice(Math.max(0, md.toLowerCase().indexOf('<details')));
  return [...part.matchAll(/^([ \t]*)```(\w*)[^\n]*\n([\s\S]*?)^\s*```/gm)].map(([, indent, lang, code]) => ({ lang, code: code.split('\n').map((l) => l.startsWith(indent) ? l.slice(indent.length) : l).join('\n') }));
}
