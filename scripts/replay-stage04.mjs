// Reproduce el corte revisado de SOFA sin descargar, cambiar ramas ni modificar el índice.
import { execFileSync, spawnSync } from 'node:child_process';
import { copyFileSync, writeFileSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createRequire } from 'node:module';

const root = fileURLToPath(new URL('../', import.meta.url));
const base = '268bb2d82a7f5f7260628c3d22ba1cb5296ae58e';
const catalog = '920d697c95feb41d53f2c407df5fdf8f4f1ebc14';
const prs = {
  367: '13c75c28082162dfe4c46a8d4ec95435eae6d170',
  379: 'e0392adf87dffc8e94f90a18562ecc1098532c24',
  391: 'c470dd51481d7d99db42e8bed6b6942d6275a28f',
  394: '3a3a01121f935015627e2c88f25dae46f56fd9f6'
};
const env = { ...process.env, GIT_NO_LAZY_FETCH: '1', GIT_NO_REPLACE_OBJECTS: '1' };
const git = (...args) => execFileSync('git', args, { cwd: root, env, maxBuffer: 80*1024*1024 });
const report = { base, prs, ok: false };
const dir = mkdtempSync(join(tmpdir(), 'sofa-qa-'));
try {
  for (const sha of [base, catalog, ...Object.values(prs)]) git('cat-file', '-e', sha + '^{commit}');
  execFileSync('tar', ['-xf', '-'], { cwd: dir, input: git('archive', '--format=tar', base) });
  for (const sha of Object.values(prs)) {
    const patch = git('diff', '--no-ext-diff', '--no-textconv', '--binary', base + '...' + sha);
    execFileSync('git', ['apply', '--binary', '-'], { cwd: dir, env, input: patch });
  }
  // Solo análisis estático de #360. No ejecutar migraciones ni heredar rutas externas.
  const inventory = join(dir, 'catalog.md');
  writeFileSync(inventory, git('show', catalog + ':docs/coordination/frontend/ETAPA02_CATALOGO.md'));
  const scan = JSON.parse(execFileSync(process.execPath, ['scripts/check-stage02.mjs'], {
    cwd: dir, env: { ...env, SOFA_REPO_ROOT: dir, SOFA_TABLE_INVENTORY: inventory }
  }));
  const { catalogTables, inSnapshots, inHistoryOnly, missing } = scan.coverage;
  report.inventory = {
    catalog, catalogTables, inSnapshots, inHistoryOnly, missing,
    snapshots: scan.snapshots, guardedSnapshots: scan.guards.length,
    localConfig: scan.localConfig, resetWorkflows: scan.resetWorkflows,
    resetExecuted: false, rlsTested: false
  };
  if (catalogTables !== inSnapshots + inHistoryOnly + missing.length) {
    throw new Error('La clasificación no coincide con el inventario.');
  }
  const script = 'scripts/qa-stage04.mjs';
  for (const file of [script, 'tests/browser/patient-flow.mjs']) {
    copyFileSync(join(root, file), join(dir, file));
  }
  env.SOFA_PLAYWRIGHT_MODULE ||= join(dirname(createRequire(import.meta.url).resolve('playwright/package.json')), 'index.mjs');
  const result = spawnSync(process.execPath, [script, '--integrated'], {
    cwd: dir, env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'inherit']
  });
  if (result.error) throw result.error;
  const run = JSON.parse(result.stdout);
  Object.assign(report, run, { ok: result.status === 0 && run.ok === true });
} catch (error) {
  report.error = error.message;
} finally {
  rmSync(dir, {recursive: true, force: true});
}
console.log(JSON.stringify(report, null, 2));
process.exitCode = report.ok ? 0 : 1;
