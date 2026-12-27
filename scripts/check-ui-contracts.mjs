// Inventario de referencias literales. No carga la aplicación ni consulta Supabase.
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const read = path => readFileSync(join(root, path), 'utf8');
const names = new Set();
for (const file of readdirSync(join(root, 'supabase/migrations')).filter(f => f.endsWith('.sql'))) {
  const sql = read('supabase/migrations/' + file).replace(/\/\*[\s\S]*?\*\/|--[^\n]*/g, ' ');
  for (const match of sql.matchAll(/^\s*create\s+(?:or\s+replace\s+)?function\s+"?public"?\s*\.\s*"?(\w+)"?\s*\(/gim)) {
    names.add(match[1].toLowerCase());
  }
}
const catalog = read('docs/coordination/frontend/ETAPA02_CATALOGO.md').split('## Tablas\n')[1];
const relations = new Set(Array.from(catalog.matchAll(/^\| `(\w+)` \|/gm), m => m[1]));
const usage = { rpc: {}, from: {} };
for (const file of readdirSync(join(root, 'js'), {recursive:true}).filter(f=>f.endsWith('.js')).sort()) {
  const source = read('js/' + file);
  for (const match of source.matchAll(/(?:\brpc|\.from)\s*\(\s*(['"])([a-z_][a-z_0-9]*)\1/g)) {
    const prefix = source.slice(0, match.index);
    if (/\bstorage\s*$/.test(prefix) || /\bArray\s*$/.test(prefix)) continue;
    const type = match[0].startsWith('.') ? 'from' : 'rpc';
    const line = prefix.split('\n').length;
    const locations = usage[type][match[2]] ??= [];
    const location = 'js/' + file + ':' + line;
    if (!locations.includes(location)) locations.push(location);
  }
}
function summary(calls, known) {
  const keys = Object.keys(calls).sort();
  return {
    unique: keys.length, locations: Object.values(calls).flat().length,
    unmatched: keys.filter(k => !known.has(k)), references: calls
  };
}
console.log(JSON.stringify({
  catalogRelations: relations.size, rpc: summary(usage.rpc, names), from: summary(usage.from, relations)
}, null, 2));
