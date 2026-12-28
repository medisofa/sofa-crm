import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

test('El inventario distingue historial, snapshots, duplicados y tablas ausentes', t => {
  const root = mkdtempSync(join(tmpdir(), 'sofa-inventory-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const migrations = join(root, 'supabase/migrations');
  mkdirSync(migrations, { recursive: true });
  mkdirSync(join(root, '.github/workflows'), { recursive: true });
  const inventory = join(root, 'catalog.md');
  const script = fileURLToPath(new URL('../scripts/check-stage02.mjs', import.meta.url));
  const check = () => JSON.parse(execFileSync(process.execPath, [script], {
    encoding: 'utf8', env: { ...process.env, SOFA_REPO_ROOT: root, SOFA_TABLE_INVENTORY: inventory },
    stdio: ['ignore', 'pipe', 'pipe']
  }));
  writeFileSync(join(migrations, 'first.sql'), 'CREATE TABLE public.a ();\nCREATE TABLE public.b ();');
  writeFileSync(join(migrations, 'a_snapshot.sql'), 'CREATE TABLE public.a ();\n-- CREATE TABLE public.c ();');
  writeFileSync(join(migrations, 'b_snapshot.sql'), 'CREATE TABLE public.a ();\nCREATE TABLE public.d ();');
  const md = ['## Tablas', '| `a` | CREATE en public |', '| `b` | CREATE en public |',
    '| `c` | Sin CREATE localizado |', '## Vistas', '| `v` | — |'].join('\n');
  writeFileSync(inventory, md);
  const { coverage, repeatedTables } = check();
  assert.equal(coverage.catalogTables, 3);
  assert.equal(coverage.inSnapshots, 1);
  assert.equal(coverage.inHistoryOnly, 1);
  assert.deepEqual(coverage.missing, ['c']);
  assert.deepEqual(coverage.snapshotsOutsideCatalog, ['d']);
  assert.deepEqual(coverage.changes.map(row => row.table), ['a']);
  assert.deepEqual(repeatedTables.a, ['a_snapshot.sql', 'b_snapshot.sql']);
  writeFileSync(inventory, md.replace('## Vistas', '| `a` | Snapshot CORE |\n## Vistas'));
  assert.throws(check, /Tabla duplicada/);
});
