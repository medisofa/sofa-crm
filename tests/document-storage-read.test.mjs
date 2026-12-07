import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const calls = [];
let result = { data: { signedUrl: 'https://example.test/signed' }, error: null };
globalThis.__storageTest = () => ({ storage: { from: bucket => ({
  createSignedUrl: async (path, ttl) => { calls.push({ bucket, path, ttl }); return result; }
}) } });
globalThis.window = { open: () => null };
const source = (await readFile(new URL('../js/services/documents.js', import.meta.url), 'utf8'))
  .replace("import { sb } from '../supabase.js';", 'const sb = () => globalThis.__storageTest();');
const { openDocument } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);

assert.equal(await openDocument({ bucket: 'clinical-records', storage_path: 'org-ficticia/documento' }), 'https://example.test/signed');
assert.deepEqual(calls.at(-1), { bucket: 'clinical-records', path: 'org-ficticia/documento', ttl: 60 });
await openDocument({ storage_path: 'org-ficticia/expediente' });
assert.deepEqual(calls.at(-1), { bucket: 'claim-documents', path: 'org-ficticia/expediente', ttl: 300 });
await assert.rejects(() => openDocument({}), /no tiene ruta/);
result = { data: null, error: new Error('Object not found') };
await assert.rejects(() => openDocument({ storage_path: 'org-ficticia/ausente' }), /registro del documento sigue intacto/);
result = { data: null, error: new Error('Access denied') };
await assert.rejects(() => openDocument({ storage_path: 'org-ficticia/denegado' }), /Access denied/);
console.log('PASS: URL firmada simulada, duración, ruta ausente y errores explícitos.');
