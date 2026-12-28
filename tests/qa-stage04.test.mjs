import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { copyFileSync, mkdirSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

function fixture(t) {
  const dir = mkdtempSync(join(tmpdir(), 'sofa-runner-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  mkdirSync(join(dir, 'scripts'));
  mkdirSync(join(dir, 'tests/browser'), { recursive: true });
  copyFileSync(new URL('../scripts/qa-stage04.mjs', import.meta.url), join(dir, 'scripts/qa-stage04.mjs'));
  writeFileSync(join(dir, 'scripts/check-imports.mjs'), 'console.log("diagnóstico")');
  for (const name of ['claims-filters', 'claims-search', 'tariff-price-editor', 'tariff-workspace']) {
    writeFileSync(join(dir, 'tests/browser', name + '.mjs'), '');
  }
  return {
    dir,
    run: (...args) => spawnSync(process.execPath, ['scripts/qa-stage04.mjs', ...args], {
      cwd: dir, encoding: 'utf8'
    })
  };
}

test('La salida JSON registra fallos y continúa con las pruebas restantes', t => {
  const { dir, run } = fixture(t);
  const pass = run();
  assert.equal(pass.status, 0);
  assert.equal(JSON.parse(pass.stdout).ok, true);
  writeFileSync(join(dir, 'tests/error.test.mjs'), 'process.exit(7)');
  const fail = run();
  assert.equal(fail.status, 1);
  const report = JSON.parse(fail.stdout);
  assert.equal(report.ok, false);
  assert.equal(report.results.find(r => r.name === 'error.test.mjs').reason, 7);
  assert.equal(report.results.at(-1).name, 'tariff-workspace');
  assert.equal(report.results.at(-1).ok, true);
});

test('El perfil integrado se detiene si faltan archivos y rechaza opciones desconocidas', t => {
  const { run } = fixture(t);
  const missing = run('--integrated');
  assert.equal(missing.status, 1);
  const report = JSON.parse(missing.stdout);
  assert.ok(report.missing.includes('tests/stage02-inventory.test.mjs'));
  assert.ok(report.missing.includes('tests/browser/stage03-claims.mjs'));
  assert.deepEqual(report.results, []);
  assert.equal(run('--unknown').status, 2);
});

test('El perfil completo exige la prueba de PostgreSQL aislada', t => {
  const { run } = fixture(t);
  const result = run('--complete');
  assert.equal(result.status, 1);
  const report = JSON.parse(result.stdout);
  assert.equal(report.profile, 'complete');
  assert.ok(report.missing.includes('scripts/qa-opening-local.sh'));
  assert.deepEqual(report.results, []);
});
