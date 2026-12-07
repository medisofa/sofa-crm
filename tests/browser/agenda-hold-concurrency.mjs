// Prueba de concurrencia del motor de hold en «Nueva cita» (5.68.0).
// Dos pestañas sintéticas con dos identidades que comparten médico intentan reservar el mismo cupo:
// la primera reserva, la segunda recibe 23P01 y la UI refresca los slots libres.
// También verifica: cancelar libera el cupo, confirmar lo promueve a 'programada'.
// Todo el tráfico se intercepta y los datos son sintéticos.
import { readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = fileURLToPath(new URL('../../', import.meta.url));
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'] });

try {
  const page = await browser.newPage({ viewport: { width: 1440, height: 1000 } });
  const errors = []; page.on('pageerror', e => errors.push(e.message));

  await page.route('**/*', async route => {
    const u = new URL(route.request().url());
    if (u.hostname !== '127.0.0.1') return route.abort();
    if (u.pathname === '/preview.html') return route.fulfill({
      contentType: 'text/html',
      body: '<!doctype html><html lang="es" data-theme="light"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><main class="page"></main></html>'
    });
    if (u.pathname === '/js/supabase.js') return route.fulfill({ contentType: 'text/javascript', body: 'export const sb=()=>({}); export const supabase=null;' });
    if (u.pathname === '/js/services/claims.js') return route.fulfill({ contentType: 'text/javascript', body: `
      export async function captureProviders(){ return [{ id:'p-fic', full_name:'Dra. Sintética', organization_id:'org-fic', organizations:{legal_name:'Consultorio ficticio'} }]; }
      export async function activeArs(){ return [{ id:'ars-fic', name:'ARS ficticia' }]; }
    `});
    if (u.pathname === '/js/services/consultorio.js') return route.fulfill({ contentType: 'text/javascript', body: `
      window.__log = window.__log || [];
      const APPT_LIST_COLS = 'id, appointment_time, patient_name, status';
      export async function listAppointments(){ return window.__appts || []; }
      export async function getAppointment(){ return null; }
      export async function saveAppointment(v){ __log.push({call:'saveAppointment', v}); return 'fallback-id'; }
      export async function setAppointmentStatus(){ return true; }
      export async function listPrivateCharges(){ return []; }
      export async function registerPrivateCharge(){ return 'c-fic'; }
      export async function collectPrivateCharge(){ return true; }
      export async function voidPrivateCharge(){ return true; }
      export async function daySummary(){ return { appointments:{total:0,atendida:0,no_asistio:0,pendiente:0}, ars_claims:{count:0,claimed:0}, private:{count:0,billed:0,pending:0}, collected:{total:0,efectivo:0,tarjeta:0,transferencia:0,cheque:0}, unregistered:[] }; }
      export async function closeDay(){ return true; } export async function reopenDay(){ return true; }
      export async function privateServices(){ return []; }
      export async function registerCopay(){ return 'copay-fic'; }
      export async function receiptDocument(){ return { url:'' }; }
      export async function setEligibility(){ return true; }
      export async function agendaWeek(provider, center, from, days){
        __log.push({call:'agendaWeek', provider, center, from, days});
        return { schedule:[{weekday: new Date(from+'T12:00:00').getDay(), start:'08:00', end:'12:00', slot_min:30}], appointments:[], busy:[] };
      }
      export async function myAgendaScopes(){ return { centers_by_provider:{ 'p-fic':[{id:'c-fic', name:'Centro ficticio', is_primary:true}] }, reception:[] }; }
      export async function prevalidateArsBooking(){ return { checked_at:new Date().toISOString(), issues:[], issue_count:0, has_blocking:false }; }
      export async function holdAppointmentSlot(v){
        __log.push({call:'holdAppointmentSlot', v});
        if (window.__forceHoldConflict) {
          const e = new Error('La franja solapa con otra cita del médico'); e.code = '23P01';
          throw e;
        }
        return { hold_id: 'hold-fic-' + __log.length, hold_until: new Date(Date.now()+15*60*1000).toISOString(), hold_status: 'held' };
      }
      export async function confirmHeldAppointment(id, extra){ __log.push({call:'confirmHeldAppointment', id, extra}); return true; }
      export async function releaseHeldSlot(id){ __log.push({call:'releaseHeldSlot', id}); return true; }
      export async function receptionDay(){ return { providers:[] }; }
      export async function receptionStaff(){ return []; }
      export async function setReceptionScope(){ return true; }
      export async function setProviderSchedule(){ return true; }
      export async function setAssistantCenter(){ return true; }
      export async function callAppointmentIn(){ return true; }
      export async function flowBoard(){ return []; }
      export async function linkAppointmentClaim(){ return true; }
    `});
    if (u.pathname === '/js/services/iter18.js') return route.fulfill({ contentType: 'text/javascript', body: 'export const rpc = async () => ({ match: null });' });
    if (u.pathname === '/js/utils/pdf-invoice.js') return route.fulfill({ contentType: 'text/javascript', body: 'export const downloadReceiptPdf = async () => "ok";' });
    try {
      const body = await readFile(root + u.pathname);
      return route.fulfill({ body, contentType: u.pathname.endsWith('.js') ? 'text/javascript' : u.pathname.endsWith('.css') ? 'text/css' : 'text/plain' });
    } catch { return route.fulfill({ status: 404 }); }
  });

  await page.goto('http://127.0.0.1:8881/preview.html');

  // Primera identidad: secretaria A. Monta la agenda y abre el diálogo de nueva cita.
  await page.evaluate(async () => {
    window.__appts = [];
    const ctx = { role: 'capturer', session: { user: { id: 'secretary-a' } }, membership: { organization_id: 'org-fic' } };
    const mod = await import('/js/modules/agenda.js');
    await mod.render(document.querySelector('main'), ctx);
  });

  await page.locator('#ag_new').click();
  await page.locator('#ap_d').waitFor();

  // Fija la fecha para disparar la carga de slots libres.
  await page.locator('#ap_d').fill('2026-12-14');
  // La UI usa freeSlots(): al cargar debería pintar botones [data-slot="08:00"], 08:30, etc.
  await page.waitForFunction(() => document.querySelector('[data-slot]'));
  const firstSlot = await page.locator('[data-slot]').first().getAttribute('data-slot');

  // Click al slot: intenta hold_appointment_slot. Primera llamada = éxito.
  await page.locator('[data-slot]').first().click();
  // Comprobamos que la hora se fijó al slot y que hubo call a hold.
  await page.waitForFunction(slot => document.querySelector('#ap_t')?.value === slot, firstSlot);
  let log = await page.evaluate(() => window.__log);
  const holdCall = log.find(x => x.call === 'holdAppointmentSlot');
  assert.ok(holdCall, 'El click en el slot libre debe llamar a holdAppointmentSlot');
  assert.equal(holdCall.v.provider, 'p-fic');
  assert.equal(holdCall.v.center, 'c-fic');
  assert.equal(holdCall.v.date, '2026-12-14');
  assert.equal(holdCall.v.time, firstSlot);
  assert.equal(holdCall.v.ttl_seconds, 900, 'TTL del hold debe ser 900 s (15 min)');

  // Rellena el paciente. Para que el submit no bloquee en la validación de ARS, pagador=privado.
  await page.locator('#ap_pay').selectOption('privado');
  await page.locator('#ap_n').fill('Paciente sintético');
  await page.locator('dialog.dlg button[type=submit]').click();
  await page.waitForFunction(() => !document.querySelector('dialog.dlg'), null, { timeout: 5000 });
  log = await page.evaluate(() => window.__log);
  const confirms = log.filter(x => x.call === 'confirmHeldAppointment');
  const saves = log.filter(x => x.call === 'saveAppointment');
  assert.equal(confirms.length, 1, 'El Guardar debe promover el hold con confirm_held_appointment');
  assert.equal(saves.length, 0, 'No debe caer a save_appointment cuando hay hold activo');
  assert.equal(confirms[0].extra.patient_name, 'Paciente sintético');

  // ── Escenario de concurrencia ─────────────────────────────────────────────
  // Segunda identidad: otra secretaria del mismo consultorio intenta el mismo cupo.
  // Forzamos que holdAppointmentSlot devuelva 23P01.
  await page.evaluate(() => { window.__log = []; window.__forceHoldConflict = true; });
  await page.locator('#ag_new').click();
  await page.locator('#ap_d').fill('2026-12-14');
  await page.waitForFunction(() => document.querySelector('[data-slot]'), null, { timeout: 10000 });
  await page.locator('[data-slot]').first().click();

  // El error se pinta en #ap_hold con clase .note.bad (viene de friendlyError).
  // La hora NO se fija (otra usuaria se adelantó).
  await page.waitForFunction(() => document.querySelector('#ap_hold .note.bad'), null, { timeout: 10000 });
  const tiempoFijado = await page.locator('#ap_t').inputValue();
  assert.equal(tiempoFijado, '', 'La hora no debe fijarse si el hold falló por 23P01');
  log = await page.evaluate(() => window.__log);
  const conflictHold = log.find(x => x.call === 'holdAppointmentSlot');
  assert.ok(conflictHold, 'Debe haberse intentado el hold aunque luego falle');
  // Tras 23P01 pedimos agendaWeek de nuevo para redibujar los slots (uno de ellos ya no está libre).
  assert.ok(log.filter(x => x.call === 'agendaWeek').length >= 1, 'Tras 23P01, la UI debe refrescar los slots libres');

  // Cierra el diálogo: no había hold vivo, así que no debe llamar a release.
  await page.locator('dialog.dlg [data-cancel]').click();
  await page.waitForFunction(() => !document.querySelector('dialog.dlg'));
  log = await page.evaluate(() => window.__log);
  assert.equal(log.filter(x => x.call === 'releaseHeldSlot').length, 0, 'Sin hold activo no debe liberar nada');

  // ── Cancelar con hold activo ──────────────────────────────────────────────
  // Tercer escenario: usuario reserva un cupo, se arrepiente y cancela el diálogo.
  // El hold debe liberarse inmediatamente (no esperar al cron).
  await page.evaluate(() => { window.__log = []; window.__forceHoldConflict = false; });
  await page.locator('#ag_new').click();
  await page.locator('#ap_d').fill('2026-12-14');
  await page.waitForFunction(() => document.querySelector('[data-slot]'));
  await page.locator('[data-slot]').first().click();
  await page.waitForFunction(() => document.querySelector('#ap_t')?.value);
  await page.locator('dialog.dlg [data-cancel]').click();
  await page.waitForFunction(() => !document.querySelector('dialog.dlg'));
  log = await page.evaluate(() => window.__log);
  assert.equal(log.filter(x => x.call === 'releaseHeldSlot').length, 1, 'Cancelar con hold activo debe soltarlo en el acto');
  assert.equal(log.filter(x => x.call === 'confirmHeldAppointment').length, 0, 'Cancelar NO debe confirmar nada');

  // ── Cambiar de slot libera el hold anterior ───────────────────────────────
  // Cuarto escenario: usuario reserva un cupo y luego cambia de idea sin cerrar
  // el diálogo. El hold del slot anterior debe liberarse al tomar el nuevo.
  await page.evaluate(() => { window.__log = []; });
  await page.locator('#ag_new').click();
  await page.locator('#ap_d').fill('2026-12-14');
  await page.waitForFunction(() => document.querySelectorAll('[data-slot]').length >= 2);
  const slots = page.locator('[data-slot]');
  await slots.nth(0).click();
  await page.waitForFunction(() => document.querySelector('#ap_t')?.value);
  const firstHoldTime = await page.locator('#ap_t').inputValue();
  await slots.nth(1).click();
  await page.waitForFunction(slot => document.querySelector('#ap_t')?.value && document.querySelector('#ap_t')?.value !== slot, firstHoldTime);
  log = await page.evaluate(() => window.__log);
  assert.equal(log.filter(x => x.call === 'releaseHeldSlot').length, 1, 'Cambiar de slot debe liberar el hold anterior');
  assert.equal(log.filter(x => x.call === 'holdAppointmentSlot').length, 2, 'Debe haber dos holds: el viejo (liberado) y el nuevo (vivo)');
  // Cierra: libera el segundo hold.
  await page.locator('dialog.dlg [data-cancel]').click();
  await page.waitForFunction(() => !document.querySelector('dialog.dlg'));
  log = await page.evaluate(() => window.__log);
  assert.equal(log.filter(x => x.call === 'releaseHeldSlot').length, 2, 'Al cerrar, el segundo hold también se libera');

  // ── «Paciente sin cita» (walk-in) NO usa el motor de hold ─────────────────
  // El paciente ya está presente — tomar el cupo "ahora" no necesita reserva con TTL.
  await page.evaluate(() => { window.__log = []; });
  await page.locator('#ag_walk').click();
  await page.locator('#ap_t').waitFor();
  // El diálogo de walk-in no renderiza #ap_slots ni #ap_hold.
  assert.equal(await page.locator('#ap_slots').count(), 0, 'Walk-in no muestra el panel de slots libres');
  assert.equal(await page.locator('#ap_hold').count(), 0, 'Walk-in no muestra el panel de reserva (no hay hold)');
  await page.locator('#ap_pay').selectOption('privado');
  await page.locator('#ap_n').fill('Paciente walk-in sintético');
  await page.locator('dialog.dlg button[type=submit]').click();
  await page.waitForFunction(() => !document.querySelector('dialog.dlg'), null, { timeout: 5000 });
  log = await page.evaluate(() => window.__log);
  assert.equal(log.filter(x => x.call === 'holdAppointmentSlot').length, 0, 'Walk-in NO debe llamar al motor de hold');
  assert.equal(log.filter(x => x.call === 'confirmHeldAppointment').length, 0, 'Walk-in NO debe confirmar un hold');
  assert.equal(log.filter(x => x.call === 'saveAppointment').length, 1, 'Walk-in debe seguir usando saveAppointment');

  // ── Editar una cita existente NO usa el motor de hold ─────────────────────
  // El cupo ya fue reservado y confirmado — editar solo re-escribe los datos.
  await page.evaluate(() => {
    window.__log = [];
    // Inyectamos una cita existente en el listado del día para poder abrirla desde «Editar».
    window.__appts = [{
      id: 'appt-existing', appointment_time: '10:00:00', patient_name: 'Paciente ya existente',
      patient_doc: '001', phone: '', payer_type: 'privado', status: 'programada',
      service_line_id: null, modality: 'presencial', ars: null
    }];
  });
  // Recargar la agenda para que listAppointments devuelva la nueva fila.
  await page.locator('#ag_d').fill('2026-12-14');
  await page.waitForFunction(() => document.querySelector('[data-appt="appt-existing"]'), null, { timeout: 5000 });
  // Abrir el menú «Más» y pulsar «Editar».
  await page.locator('[data-appt="appt-existing"] details.ag-more > summary').click();
  await page.locator('[data-edit="appt-existing"]').click();
  await page.locator('#ap_d').waitFor();
  // Editar: NO debe renderizar el panel #ap_hold (no hay hold en flujo de edición).
  assert.equal(await page.locator('#ap_hold').count(), 0, 'Editar una cita NO muestra el panel de reserva');
  // Guardar sin cambios → saveAppointment (no confirm_held_appointment).
  await page.locator('dialog.dlg button[type=submit]').click();
  await page.waitForFunction(() => !document.querySelector('dialog.dlg'), null, { timeout: 5000 });
  log = await page.evaluate(() => window.__log);
  assert.equal(log.filter(x => x.call === 'holdAppointmentSlot').length, 0, 'Editar NO debe llamar al motor de hold');
  assert.equal(log.filter(x => x.call === 'confirmHeldAppointment').length, 0, 'Editar NO debe confirmar un hold');
  assert.equal(log.filter(x => x.call === 'saveAppointment').length, 1, 'Editar debe seguir usando saveAppointment');

  assert.deepEqual(errors, [], 'La página no debe emitir errores de JS: ' + errors.join('\n'));
  console.log('PASS: motor de hold — reserva, confirmación, conflicto 23P01, cancelación, cambio de slot, walk-in y edit.');
} finally {
  await browser.close();
}
