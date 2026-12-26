// Inventario estático de ETAPA 02. No abre conexiones ni ejecuta SQL.
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const dir = join(root, 'supabase/migrations');
const tables = new Map();
const policies = new Map();
const functions = new Set();
const snapshotFunctions = new Set();
const guards = [];
const snapshots = [];
function record(index, key, file) {
  if (!index.has(key)) index.set(key, []);
  index.get(key).push(file);
}
for (const file of readdirSync(dir).filter(f => f.endsWith('.sql')).sort()) {
  const sql = readFileSync(join(dir, file), 'utf8')
    .replace(/\/\*[\s\S]*?\*\/|--[^\n]*/g, ' ');
  const snapshot = file.endsWith('_snapshot.sql');
  for (const [, name] of sql.matchAll(/^\s*create\s+(?:or\s+replace\s+)?function\s+"?app"?\s*\.\s*"?(\w+)"?\s*\(/gim)) {
    functions.add(name);
    if (snapshot) snapshotFunctions.add(name);
  }
  if (!snapshot) continue;
  snapshots.push(file);
  if (/\bdo\s+\$\w*\$\s*begin\s+raise\s+exception/i.test(sql)) guards.push(file);
  for (const [, table] of sql.matchAll(/^\s*create\s+table\s+(?:if\s+not\s+exists\s+)?"?public"?\."?(\w+)/gim)) {
    record(tables, table, file);
  }
  for (const [, policy, table] of sql.matchAll(/^\s*create\s+policy\s+"?(\w+)"?\s+on\s+"?public"?\."?(\w+)/gim)) {
    record(policies, table + '.' + policy, file);
  }
}
const repeated = index => Object.fromEntries([...index].filter(([, files]) => files.length > 1));
const workflows = join(root, '.github/workflows');
const report = {
  snapshots: snapshots.length,
  guards,
  publicTables: tables.size,
  repeatedTables: repeated(tables),
  repeatedPolicies: repeated(policies),
  appFunctionNames: functions.size,
  snapshotFunctionNames: snapshotFunctions.size,
  localConfig: existsSync(join(root, 'supabase/config.toml')),
  resetWorkflows: readdirSync(workflows).filter(file => /\.ya?ml$/.test(file)
    && /\bsupabase\s+db\s+reset\b/i.test(readFileSync(join(workflows, file), 'utf8')))
};
// Entrada opcional local. Un nombre de función por línea, sin esquema ni parámetros.
if (process.argv[2]) {
  const catalog = new Set(readFileSync(process.argv[2], 'utf8').split(/\r?\n/).map(s => s.trim()).filter(Boolean));
  if (!catalog.size || [...catalog].some(name => !/^\w+$/.test(name))) throw Error('Catálogo de nombres no válido');
  report.catalogNames = catalog.size;
  report.unmatchedNames = [...catalog].filter(name => !functions.has(name)).sort();
}
console.log(JSON.stringify(report, null, 2));
