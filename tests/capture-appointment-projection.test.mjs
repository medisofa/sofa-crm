import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const calls = [];
let result = { data: { id: 'cita-ficticia', patient_name: 'Paciente ficticio' }, error: null };
globalThis.__appointmentTest = () => ({ from: table => ({ select: columns => ({ eq: (key, value) => ({
  maybeSingle: async () => { calls.push({ table, columns, key, value }); return result; }
}) }) }) });
const source = (await readFile(new URL('../js/services/consultorio.js', import.meta.url), 'utf8'))
  .replace("import { sb } from '../supabase.js';", 'const sb = () => globalThis.__appointmentTest();');
const { getAppointmentForCapture, getAppointment } = await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);

assert.equal((await getAppointmentForCapture('cita-ficticia')).patient_name, 'Paciente ficticio');
const request = calls.at(-1);
assert.equal(request.table, 'appointments');
assert.equal(request.key, 'id');
assert.equal(request.value, 'cita-ficticia');
assert.deepEqual(new Set(request.columns.split(',').map(x => x.trim())), new Set([
  'id', 'provider_id', 'ars_id', 'appointment_date', 'patient_name', 'member_number',
  'authorization_number', 'patient_doc', 'authorization_date'
]));
assert.ok(!request.columns.includes('clinical_json') && !request.columns.includes('*'));
result = { data: null, error: new Error('error simulado') };
await assert.rejects(() => getAppointmentForCapture('cita-ficticia'), /error simulado/);
result = { data: null, error: null };
await getAppointment('cita-ficticia');
assert.equal(calls.at(-1).columns, '*, ars(name)', 'el contrato clínico anterior no cambió');
console.log('PASS: proyección administrativa, errores y contrato clínico sin cambios (cliente simulado).');
