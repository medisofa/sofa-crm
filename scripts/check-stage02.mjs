// Inventario estático de ETAPA 02. No abre conexiones ni ejecuta SQL.
import { readFileSync, readdirSync, existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const root = process.env.SOFA_REPO_ROOT || fileURLToPath(new URL('../', import.meta.url));
const dir = join(root, 'supabase/migrations');
const tables = new Map();
const historical = new Map();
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
  if (snapshot && /\bdo\s+\$\w*\$\s*begin\s+raise\s+exception/i.test(sql)) guards.push(file);
  for (const [, table] of sql.matchAll(/^\s*create\s+table\s+(?:if\s+not\s+exists\s+)?"?public"?\."?(\w+)/gim)) {
    record(snapshot ? tables : historical, table, file);
  }
  if (!snapshot) continue;
  snapshots.push(file);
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
// El inventario es opcional y puede proceder de un checkout distinto al de las migraciones.
if (process.env.SOFA_TABLE_INVENTORY) {
  const md = readFileSync(process.env.SOFA_TABLE_INVENTORY, 'utf8');
  const section = md.match(/^## Tablas\s*$(.*?)^## Vistas\s*$/ms)?.[1];
  const catalog = new Map();
  for (const [, table, status] of (section || '').matchAll(/^\| `(\w+)` \| ([^|]+) \|/gm)) {
    if (catalog.has(table)) throw Error('Tabla duplicada en el inventario: ' + table);
    catalog.set(table, status);
  }
  if (!catalog.size) throw Error('No se encontró el inventario de tablas');
  const changes = [];
  const missing = [];
  let inSnapshots = 0, inHistoryOnly = 0;
  for (const [table, previous] of catalog) {
    let status = 'Sin CREATE localizado';
    if (tables.has(table)) {
      status = 'Snapshot CORE';
      inSnapshots++;
    } else if (historical.has(table)) {
      status = 'CREATE en public';
      inHistoryOnly++;
    } else {
      missing.push(table);
    }
    if (previous !== status) changes.push({
      table, previous, status, files: tables.get(table) || historical.get(table) || []
    });
  }
  report.coverage = {
    catalogTables: catalog.size, inSnapshots, inHistoryOnly, missing, changes,
    snapshotsOutsideCatalog: [...tables.keys()].filter(t => !catalog.has(t))
  };
}
console.log(JSON.stringify(report, null, 2));
