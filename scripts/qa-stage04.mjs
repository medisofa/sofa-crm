// Ejecutar desde un checkout de confianza. Solo usa pruebas y módulos locales.
import { spawnSync } from 'node:child_process';
import { existsSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';

const cwd = fileURLToPath(new URL('../', import.meta.url));
const args = process.argv.slice(2);
const integrated = args.includes('--integrated');
if (args.length > 1 || (args.length && !integrated)) {
  console.error('Uso: node scripts/qa-stage04.mjs [--integrated]');
  process.exit(2);
}
const suites = [
  ['imports', 'scripts/check-imports.mjs'],
  ...readdirSync(join(cwd, 'tests')).filter(f => f.endsWith('.test.mjs')).sort()
    .map(f => [f, 'tests/' + f])
];
const browser = ['claims-filters', 'claims-search', 'tariff-price-editor', 'tariff-workspace'];
if (integrated) {
  browser.push('patients-list', 'patient-flow', 'stage03-patients', 'stage03-claims', 'hospital-support', 'hospital-workflow',
    'mi-habilitacion', 'claims-lot', 'claim-authorization', 'tariff-import', 'submission-invoice', 'submission-quality', 'reconciliation-workspace', 'agenda-respuestas');
}
for (const name of browser) suites.push([name, 'tests/browser/' + name + '.mjs']);

const missing = suites.map(([, file]) => file);
if (integrated) missing.push('scripts/check-stage02.mjs', 'tests/stage02-inventory.test.mjs', 'scripts/qa-stage03.mjs', 'tests/stage03.test.mjs');
const report = {
  profile: integrated ? 'integrated' : 'base',
  node: process.version,
  missing: missing.filter(file => !existsSync(join(cwd, file))),
  results: []
};
if (report.missing.length === 0) {
  for (const [name, file] of suites) {
    const started = Date.now();
    const result = spawnSync(process.execPath, [file], {
      cwd, encoding: 'utf8', timeout: 90000, killSignal: 'SIGKILL'
    });
    const ok = result.status === 0 && !result.error;
    const reason = result.error?.code ?? result.signal ?? result.status;
    report.results.push({name, ok, durationMs: Date.now() - started, ...(!ok && {reason})});
    console.error(ok ? 'PASS' : 'FAIL', name);
    if (!ok) console.error(result.stderr || result.stdout || reason);
  }
}
report.ok = report.missing.length === 0 && report.results.every(row => row.ok);
console.log(JSON.stringify(report, null, 2));
process.exitCode = report.ok ? 0 : 1;
