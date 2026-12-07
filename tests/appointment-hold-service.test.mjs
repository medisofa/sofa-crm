// Verifica la adopción del motor de hold en js/services/consultorio.js (5.68.0).
// Inyecta un sb() de prueba y prueba que holdAppointmentSlot / confirmHeldAppointment / releaseHeldSlot
// llaman exactamente al RPC de la migración 20261203_appointments_hold_motor con los argumentos esperados.
// Patrón idéntico a capture-appointment-projection.test.mjs: nunca toca Supabase real.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const calls = [];
let rpcQueue = [];
globalThis.__holdTest = () => ({
  rpc: async (fn, args) => {
    calls.push({ fn, args });
    const next = rpcQueue.shift();
    if (next && next instanceof Error) throw next;
    return { data: next === undefined ? null : next, error: null };
  }
});

const source = (await readFile(new URL('../js/services/consultorio.js', import.meta.url), 'utf8'))
  .replace("import { sb } from '../supabase.js';", 'const sb = () => globalThis.__holdTest();');
const { holdAppointmentSlot, confirmHeldAppointment, releaseHeldSlot } =
  await import(`data:text/javascript;base64,${Buffer.from(source).toString('base64')}`);

// 1 · Reservar un cupo con todos los argumentos: defaults de duración y TTL, payer por defecto 'ars'.
rpcQueue.push([{ hold_id: 'hold-ficticio', hold_until: '2026-12-07T15:00:00Z', hold_status: 'held' }]);
const h = await holdAppointmentSlot({
  provider: 'provider-ficticio', center: 'center-ficticio', date: '2026-12-07', time: '09:00',
  duration: 30, patient_name: 'Reserva temporal', ttl_seconds: 900
});
assert.equal(h.hold_id, 'hold-ficticio');
const held = calls.at(-1);
assert.equal(held.fn, 'hold_appointment_slot');
assert.equal(held.args.p_provider, 'provider-ficticio');
assert.equal(held.args.p_center, 'center-ficticio');
assert.equal(held.args.p_date, '2026-12-07');
assert.equal(held.args.p_time, '09:00');
assert.equal(held.args.p_duration_min, 30);
assert.equal(held.args.p_ttl_seconds, 900);
assert.equal(held.args.p_payer, 'ars', 'Pagador por defecto = ars (coincide con la firma del RPC)');

// 2 · Con payer privado, p_ars debe ir null aun si se envió un id (patrón de la UI: ars solo con ars).
rpcQueue.push([{ hold_id: 'hold-2', hold_until: '2026-12-07T15:15:00Z', hold_status: 'held' }]);
await holdAppointmentSlot({ provider: 'p', date: '2026-12-07', time: '09:30', payer: 'privado', ars: 'ars-ficticio' });
assert.equal(calls.at(-1).args.p_payer, 'privado');
assert.equal(calls.at(-1).args.p_ars, null, 'ars se descarta cuando el pagador no es ars');

// 3 · Confirmar: promueve el hold a status=programada. Pasa todos los campos del paciente que trajo el formulario.
rpcQueue.push(null);
await confirmHeldAppointment('hold-ficticio', {
  patient_name: '  Paciente ficticio  ', patient_doc: '001-ficticio', phone: '809-000-0000',
  authorization: 'AUTH-FIC', reason: 'Control'
});
const confirmed = calls.at(-1);
assert.equal(confirmed.fn, 'confirm_held_appointment');
assert.equal(confirmed.args.p_hold_id, 'hold-ficticio');
assert.equal(confirmed.args.p_patient_name, '  Paciente ficticio  ', 'El RPC recibe el valor tal cual; el trim lo hace la BD con nullif(trim(...),""))');
assert.equal(confirmed.args.p_patient_doc, '001-ficticio');
assert.equal(confirmed.args.p_authorization, 'AUTH-FIC');

// 4 · Liberar: el dueño del hold lo cede si cerró el diálogo sin confirmar.
rpcQueue.push(null);
await releaseHeldSlot('hold-ficticio');
const released = calls.at(-1);
assert.equal(released.fn, 'release_held_slot');
assert.equal(released.args.p_hold_id, 'hold-ficticio');

// 5 · Un hold que choca con otra cita debe propagar el error (23P01). La UI lo refleja al usuario.
rpcQueue.push(Object.assign(new Error('La franja solapa con otra cita del médico'), { code: '23P01' }));
await assert.rejects(
  () => holdAppointmentSlot({ provider: 'p', date: '2026-12-07', time: '09:00' }),
  /solapa/
);

console.log('PASS: hold motor — hold / confirm / release llaman al RPC correcto con los argumentos esperados.');
