/**
 * SOFA · Etapa 02 Fase B · reset del memory de captura rápida al cambiar identidad.
 *
 * Replica el patrón de `scopeAgendaMemory` para el objeto `memory` interno de
 * `js/modules/capture.js` (médico, ARS, fecha, clínica, modalidad y contador
 * de la sesión). Si la terna (user_id, organization_id, role, viewAs.sessionId)
 * cambia entre renders, el objeto debe volver a sus defaults — nunca arrastrar
 * selecciones de otra identidad.
 *
 * El hallazgo que motiva este test: `memory.clinic` es texto libre no filtrado
 * por RLS. Si un admin usaba «Ver como» organización A y escribía un centro,
 * al volver a su identidad real seguía viendo (y potencialmente guardando) ese
 * centro en la nueva reclamación. `memory.sessionCount` tenía el mismo
 * problema para la cuenta visible del badge.
 */
import assert from 'node:assert/strict';
import { scopeAgendaMemory } from '../js/utils/agenda-context.js';

const ctx = (user, org, role = 'capturer', sessionId) => ({
  session: { user: { id: user } },
  membership: { organization_id: org },
  role,
  viewAs: sessionId ? { sessionId } : null,
});

const MEMORY_DEFAULTS = { provider: '', ars: '', date: '', clinic: '', careMode: 'ambulatorio', sessionCount: 0 };
const fresh = () => ({ ...MEMORY_DEFAULTS });

// --- Identidades sintéticas usadas en cada escenario ---
const identidadReal       = ctx('synthetic-admin-1', 'synthetic-org-real');
const identidadVerComoA   = ctx('synthetic-admin-1', 'synthetic-org-real', 'admin', 'support-ver-como-A');
const identidadVerComoB   = ctx('synthetic-admin-1', 'synthetic-org-real', 'admin', 'support-ver-como-B');
const otroUsuario         = ctx('synthetic-admin-2', 'synthetic-org-real');

// --- 1) Primera visita en identidad real: memory arranca con defaults ---
const mem = fresh();
scopeAgendaMemory(mem, identidadReal, MEMORY_DEFAULTS);
assert.deepEqual(
  { provider: mem.provider, ars: mem.ars, date: mem.date, clinic: mem.clinic, careMode: mem.careMode, sessionCount: mem.sessionCount },
  MEMORY_DEFAULTS,
  'memory arranca con defaults en la primera visita'
);

// --- 2) El usuario captura dos reclamaciones (memory acumula) ---
Object.assign(mem, {
  provider: 'synthetic-provider-real',
  ars: 'synthetic-ars-real',
  date: '2026-12-07',
  clinic: 'Clínica real del admin',
  careMode: 'ambulatorio',
  sessionCount: 2,
});
scopeAgendaMemory(mem, identidadReal, MEMORY_DEFAULTS);
assert.equal(mem.provider, 'synthetic-provider-real', 'memory sobrevive dentro de la misma identidad');
assert.equal(mem.sessionCount, 2, 'sessionCount sobrevive dentro de la misma identidad');
assert.equal(mem.clinic, 'Clínica real del admin', 'clinic sobrevive dentro de la misma identidad');

// --- 3) El admin entra en modo «Ver como» organización A → memory se reinicia ---
scopeAgendaMemory(mem, identidadVerComoA, MEMORY_DEFAULTS);
assert.equal(mem.provider, '', 'provider se borra al entrar en Ver como');
assert.equal(mem.clinic, '', 'clinic se borra al entrar en Ver como');
assert.equal(mem.sessionCount, 0, 'sessionCount se borra al entrar en Ver como');

// --- 4) Captura en Ver como A: memory se llena con datos de organización A ---
Object.assign(mem, { provider: 'synthetic-provider-A', clinic: 'Centro de organización A', sessionCount: 1 });

// --- 5) Vuelve a su identidad real: memory NO arrastra los datos de A ---
scopeAgendaMemory(mem, identidadReal, MEMORY_DEFAULTS);
assert.equal(mem.provider, '', 'provider de organización A no persiste al volver a identidad real');
assert.equal(mem.clinic, '', 'clinic de organización A no persiste al volver a identidad real');
assert.equal(mem.sessionCount, 0, 'sessionCount de organización A no persiste al volver a identidad real');

// --- 6) Cambio de sesión de soporte (A → B): también resetea ---
Object.assign(mem, { provider: 'x', clinic: 'y', sessionCount: 3 });
scopeAgendaMemory(mem, identidadVerComoA, MEMORY_DEFAULTS);   // marca en scope A
Object.assign(mem, { provider: 'xA', clinic: 'yA', sessionCount: 5 });
scopeAgendaMemory(mem, identidadVerComoB, MEMORY_DEFAULTS);   // cambio de sesión
assert.equal(mem.provider, '', 'provider no sobrevive entre sesiones de soporte distintas');
assert.equal(mem.sessionCount, 0, 'sessionCount no sobrevive entre sesiones de soporte distintas');

// --- 7) Cambio de usuario (login diferente desde la misma pestaña): resetea ---
Object.assign(mem, { provider: 'Z', sessionCount: 9 });
scopeAgendaMemory(mem, otroUsuario, MEMORY_DEFAULTS);
assert.equal(mem.provider, '', 'cambio de usuario borra el memory');
assert.equal(mem.sessionCount, 0, 'cambio de usuario borra el contador');

// --- 8) Contexto sin user ni org (sesión no iniciada): resetea también ---
Object.assign(mem, { provider: 'anonimo', sessionCount: 1 });
scopeAgendaMemory(mem, {}, MEMORY_DEFAULTS);
assert.equal(mem.provider, '', 'contexto vacío resetea');
assert.equal(mem.sessionCount, 0, 'contexto vacío resetea el contador');

console.log('PASS: capture memory se reinicia al cambiar identidad, organización, sesión de soporte o cuando el contexto no está autenticado.');
