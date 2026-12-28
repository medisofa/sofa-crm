import test from 'node:test';
import assert from 'node:assert/strict';
import { sample } from '../scripts/qa-stage03.mjs';

const data = sample('2028-03-01');
test('Fechas UTC y datos reproducibles incluso en año bisiesto', () => {
  assert.deepEqual(sample(data.date), data);
  assert.equal(data.appointments[4].date, '2028-02-29');
  assert.deepEqual(sample('2029-01-01').patients, data.patients);
  assert.throws(() => sample('2027-02-29'), /Fecha inválida/);
});

test('Volumen, perfiles y claves sintéticas únicas', () => {
  const {orgs, ars, patients, roles, appointments, tariffs, claims} = data;
  assert.deepEqual([orgs, ars, patients, roles, appointments, tariffs, claims].map(a=>a.length),
    [3,3,20,11,10,3,5]);
  assert.equal(new Set(roles.map(r=>r.role)).size, 11);
  assert.equal(new Set(appointments.map(a=>a.status)).size, 4);
  const ids = [...orgs,...ars,...patients,...appointments,...tariffs,...claims].map(r=>r.id);
  assert.equal(new Set(ids).size, ids.length);
  for (const id of ids) assert.match(id, /^[a-f0-9]{8}-[a-f0-9]{4}-5[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}$/);
  for (const row of [...roles,...patients,...tariffs]) assert.ok(orgs.some(o=>o.id===row.organization_id));
  for (const t of tariffs) assert.ok(ars.some(a=>a.id===t.ars_id));
});

function checkLinks({patients, appointments, claims, tariffs}) {
  for (const row of [...appointments, ...claims]) {
    assert.ok(patients.some(p=>p.id===row.patient_id && p.organization_id===row.organization_id), 'Paciente ajeno');
  }
  for (const c of claims) {
    assert.ok(tariffs.some(t=>t.id===c.tariff_id && t.organization_id===c.organization_id), 'Tarifa ajena');
    assert.deepEqual(c.history.map(h=>h.status), ['borrador','enviada','aprobada','pagada']);
    assert.ok(c.history.every((h,i)=>!i || h.date>c.history[i-1].date));
  }
}
test('Vínculos por centro y ciclo de reclamación', () => {
  checkLinks(data);
  const bad = structuredClone(data);
  bad.claims[0].tariff_id = bad.tariffs[1].id;
  assert.throws(()=>checkLinks(bad), /Tarifa ajena/);
  bad.appointments[0].patient_id = bad.patients[1].id;
  assert.throws(()=>checkLinks(bad), /Paciente ajeno/);
});
