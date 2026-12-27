import { createHash } from 'node:crypto';
import { pathToFileURL } from 'node:url';
import { ROLES } from '../js/utils/permissions.js';

// UUID v5 con el espacio de nombres DNS de RFC 9562.
function id(key) {
  const bytes = createHash('sha1')
    .update(Buffer.from('6ba7b8109dad11d180b400c04fd430c8', 'hex'))
    .update('sofa.invalid/qa/' + key).digest().subarray(0, 16);
  bytes[6] = (bytes[6] & 15) | 80;
  bytes[8] = (bytes[8] & 63) | 128;
  return bytes.toString('hex').replace(/^(.{8})(....)(....)(....)(.*)$/, '$1-$2-$3-$4-$5');
}

export function sample(date = new Date().toISOString().slice(0, 10)) {
  const start = Date.parse(date + 'T00:00:00Z');
  const day = offset => new Date(start + offset * 86400000).toISOString().slice(0, 10);
  if (!Number.isFinite(start) || day(0) !== date) throw new Error('Fecha inválida. Usa AAAA-MM-DD.');
  const rows = (length, fn) => Array.from({ length }, (_, i) => fn(i));
  const orgs = ['A','B','C'].map(letter => ({ id: id('org'+letter), name: 'Centro QA '+letter }));
  const ars = ['A','B','C'].map(letter => ({ id: id('ars'+letter), name: 'ARS Ejemplo '+letter }));
  const roles = Object.keys(ROLES).map((role, i) => ({ role, organization_id: orgs[i%3].id }));
  const patients = rows(20, i => ({
    id: id('patient'+i), organization_id: orgs[i%3].id,
    name: 'Paciente QA '+String(i+1).padStart(2,'0')
  }));
  const link = i => ({ organization_id: patients[i].organization_id, patient_id: patients[i].id });
  const appointments = rows(10, i => ({
    id: id('visit'+i), ...link(i), date: day(i-5),
    status: i < 4 ? 'atendida' : i === 4 ? 'cancelada' : i === 5 ? 'confirmada' : 'pendiente'
  }));
  const tariffs = orgs.map((org, i) => ({
    id: id('rate'+i), organization_id: org.id, ars_id: ars[i].id,
    service: 'Consulta QA', amount: 100+i
  }));
  const claims = rows(5, i => ({
    id: id('claim'+i), ...link(i), tariff_id: tariffs[i%3].id,
    history: ['borrador','enviada','aprobada','pagada'].map((status, j) =>
      ({ status, date: day(-30+i+j*5) }))
  }));
  return { synthetic: true, date, orgs, ars, roles, patients, appointments, tariffs, claims };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  console.log(JSON.stringify(sample(process.argv[2]), null, 2));
}
