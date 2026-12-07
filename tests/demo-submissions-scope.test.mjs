import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const sample = [
  { id: 'real-ficticia', is_demo: false, lines: 1, status: 'borrador' },
  { id: 'demo-ficticia', is_demo: true, lines: 1, status: 'borrador' }
];
const calls = [];
function query() {
  let rows = [...sample];
  const q = {
    select() { return q; },
    gt(key, value) { rows = rows.filter(r => r[key] > value); return q; },
    in(key, values) { rows = rows.filter(r => values.includes(r[key])); return q; },
    eq(key, value) { rows = rows.filter(r => r[key] === value); return q; },
    order() { return q; },
    limit() { return Promise.resolve({ data: rows, error: null }); },
    range() { return Promise.resolve({ data: rows, count: rows.length, error: null }); }
  };
  return q;
}
globalThis.__demoScopeSb = () => ({
  from: () => query(),
  rpc: async (name, args) => { calls.push({ name, args }); return { data: [], error: null }; }
});
const source = (await readFile(new URL('../js/services/submissions.js', import.meta.url), 'utf8'))
  .replace("import { sb } from '../supabase.js';", 'const sb = () => globalThis.__demoScopeSb();');
const api = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);

assert.deepEqual((await api.listPendingLots({ realOnly: true })).map(r => r.id), ['real-ficticia']);
assert.equal((await api.listPendingLots()).length, 2, 'control positivo: fixture contiene DEMO');
assert.deepEqual((await api.listSubmissions({ realOnly: true })).data.map(r => r.id), ['real-ficticia']);
assert.equal((await api.listSubmissions()).data.length, 2);
await api.submissionSummary({ realOnly: true });
assert.deepEqual(calls.at(-1), { name: 'submission_summary_kpis', args: { p_real_only: true } });
console.log('PASS: ámbito real en listas simuladas y parámetro de resumen; RPC no ejecutada.');
