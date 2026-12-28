/**
 * SOFA · Consultorio (Iteración 16): agenda diaria del médico y su asistente, cobros a pacientes privados
 * y cuadre del día. Se muestra dentro de "Trabajo de hoy" (médico y secretaria) y como pantalla propia (#/agenda).
 * Los cobros privados son solo control de caja: no generan honorario SOFA.
 */
import { html, render as paint, $ } from '../utils/dom.js';
import { toast, friendlyError, opt, formDialog, fieldError, loadingView, emptyView, confirmDialog, busy } from '../utils/ui.js';
import { money, todayISO, date } from '../utils/formatters.js';
import { can, canOpen } from '../utils/permissions.js';
import { captureProviders, activeArs } from '../services/claims.js';
import {
  listAppointments, saveAppointment, setAppointmentStatus, listPrivateCharges, registerPrivateCharge, collectPrivateCharge,
  voidPrivateCharge, daySummary, closeDay, reopenDay, privateServices, registerCopay, receiptDocument, setEligibility, agendaWeek, myAgendaScopes,
  prevalidateArsBooking,
  holdAppointmentSlot, confirmHeldAppointment, releaseHeldSlot
} from '../services/consultorio.js';
import { visitFields, bindVisitFields, validVisitLink, isVirtual, visitReminder } from '../utils/virtual-visit.js';
import { APPT_STATUS } from '../utils/appointment-status.js';
import { freeSlots } from '../utils/agenda-slots.js';
import { agendaNavigation, AGENDA_WORKSPACE_ENABLED as unified } from '../utils/agenda-navigation.js';
import { scopeAgendaMemory } from '../utils/agenda-context.js';

const METHODS = { efectivo: 'Efectivo', tarjeta: 'Tarjeta', transferencia: 'Transferencia', cheque: 'Cheque', pendiente: 'Pendiente (paga después)' };
const hhmm = (t) => (t ? String(t).slice(0, 5) : '—');
const ELIG = { verificada: ['Elegible ✓', 'ok'], no_elegible: ['No elegible', 'bad'], no_verificada: ['Elegibilidad sin verificar', 'warn'] };
const ELIG_SRC = { portal_ars: 'Portal de la ARS', sisalril: 'Consulta de afiliación SISALRIL', senasa: 'Consulta SeNaSa', telefono: 'Llamada a la ARS', otro: 'Otro' };
const mem = { provider: '', date: '' };   // se conserva durante la sesión

/** La semana en el celular abre aquí el día para actuar sobre sus citas. */
export function openDay(provider, day) { mem.provider = provider; mem.date = day; location.hash = '#/agenda'; }

/** 5.35.2 · Botón WhatsApp zero-cost en agenda: abre wa.me con el mensaje prellenado.
 *  No envía nada desde SOFA; la persona (asistente/médico) revisa el texto en WhatsApp y envía.
 *  Normaliza el teléfono asumiendo RD (+1 809/829/849) cuando viene local de 10 dígitos. */
function waNormalize(raw) {
  const digits = String(raw || '').replace(/\D+/g, '');
  if (!digits) return '';
  if (digits.length === 10 && /^(809|829|849)/.test(digits)) return '1' + digits;   // RD local → +1 AAA XXX XXXX
  if (digits.length === 11 && digits.startsWith('1')) return digits;                // ya E.164 sin signo
  return digits;                                                                     // otro país ya con prefijo
}

function openWhatsApp(a, provider) {
  const num = waNormalize(a.phone);
  if (!num) { toast('El paciente no tiene teléfono registrado.', 'bad'); return; }
  const dateStr = (() => { try { return date(a.appointment_date); } catch { return a.appointment_date || ''; } })();
  const nombre = (a.patient_name || '').split(/\s+/).slice(0, 2).join(' ');   // solo nombre y 1er apellido
  const medico = provider?.full_name ? `con ${provider.full_name}` : 'con su médico';
  const hora = a.appointment_time ? String(a.appointment_time).slice(0, 5) : '';
  // El motivo puede revelar un dato de salud: no viaja en el mensaje.
  const texto = `Hola ${nombre}, le recordamos su cita ${medico} el ${dateStr} a las ${hora}. Por favor confirme su asistencia respondiendo a este mensaje. Gracias.${visitReminder(a)}`;
  const url = `https://wa.me/${num}?text=${encodeURIComponent(texto)}`;
  window.open(url, '_blank', 'noopener');
}

export async function render(main, ctx) {
  paint(main, html`<div class="page-head ag-day-head"><div class="t"><h2>Agenda del consultorio</h2><p>Citas del día, cobros a pacientes privados y cuadre de caja.</p></div>${unified ? '' : html`<div class="actions"><a class="btn" href="#/agenda-semana">Ver la semana</a></div>`}</div>${agendaNavigation(ctx.role, 'agenda')}<div id="ag"></div>`);
  return renderAgenda($('#ag', main), ctx);
}

/** Bloque reutilizable (Trabajo de hoy o pantalla propia) */
export async function renderAgenda(box, ctx) {
  const role = ctx.role;
  // 5.68 · Resetea la memoria del módulo al cambiar de identidad (login/logout o «Ver como»).
  // Evita que una secretaria/admin que miró al Dr. X vea persistido ese filtro al pasar a Dr. Y.
  const shared = scopeAgendaMemory(mem, ctx, { provider: '', date: '' });
  paint(box, loadingView(3));
  let providers = []; let ars = [];
  try { [providers, ars] = await Promise.all([captureProviders(), activeArs()]); } catch (err) { paint(box, html`<div class="note bad">${friendlyError(err)}</div>`); return; }
  if (!document.body.contains(box)) return;
  if (unified && shared.selectedOrg) providers = providers.filter(p => p.organization_id === shared.selectedOrg);
  if (!providers.length) { paint(box, emptyView('Sin médicos', role === 'capturer' ? 'Tu usuario todavía no tiene médicos asignados.' : 'No hay médicos visibles para tu usuario.')); return; }
  if (unified) {
    const selected = providers.find(p => p.id === shared.provider) || providers.find(p => p.organization_id === shared.org);
    if (selected) mem.provider = selected.id;
    if (shared.date) mem.date = shared.date;
  }
  if (!providers.some((p) => p.id === mem.provider)) mem.provider = providers[0].id;
  mem.date = mem.date || todayISO();
  const canReopen = role === 'client' || can('onboarding.override', role);

  const cashPanel = (id, title) => html`<div class="card ag-day-cash">
    <h2>${title}</h2>
    <button type="button" class="ag-day-mobile" aria-expanded="false" aria-controls="${id}">${title}<small id="${id}_brief"></small></button>
    <div id="${id}"></div>
  </div>`;

  paint(box, html`
    <div class="toolbar ag-day-tools" style="margin:0 0 10px">
      ${providers.length > 1 ? html`<label class="sr-only" for="ag_p">Médico</label><select class="input" id="ag_p" style="width:auto">${providers.map((p) => opt(p.id, p.full_name, mem.provider))}</select>` : html`<b>${providers[0].full_name}</b>`}
      <div class="ag-day-date">
        <button type="button" class="btn ag-day-mobile" id="ag_prev" aria-label="Día anterior">‹</button>
        <label class="sr-only" for="ag_d">Fecha</label><input class="input" id="ag_d" type="date" value="${mem.date}" style="width:auto">
        <button type="button" class="btn ag-day-mobile" id="ag_next" aria-label="Día siguiente">›</button>
      </div>
      <button class="btn primary" id="ag_new">+ Nueva cita</button><button class="btn" id="ag_walk">+ Paciente sin cita</button>
    </div>
    <div class="grid two" style="align-items:start">
      <div class="card ag-day-list"><h2>Agenda del día</h2><div id="ag_list"></div></div>
      <div>${cashPanel('ag_sum', 'Cuadre del día')}
        <div style="margin-top:14px">${cashPanel('ag_chg', 'Cobros privados')}</div></div>
    </div>`);
  const el = (id) => $(`#${id}`, box);
  const alive = () => document.body.contains(box);
  let appts = []; let charges = []; let summary = null;

  let request = 0;
  async function load() {
    const seq = ++request;
    if (unified) {
      if (shared.provider !== mem.provider) shared.center = '';
      Object.assign(shared, { provider: mem.provider, date: mem.date, org: providers.find(p => p.id === mem.provider)?.organization_id });
    }
    appts = []; charges = []; summary = null;
    el('ag_sum_brief').textContent = '';
    el('ag_chg_brief').textContent = '';
    paint(el('ag_sum'), loadingView(1));
    paint(el('ag_chg'), loadingView(1));
    paint(el('ag_list'), loadingView(3));
    try {
      const result = await Promise.all([listAppointments(mem.provider, mem.date), listPrivateCharges(mem.provider, mem.date), daySummary(mem.provider, mem.date)]);
      if (seq !== request || !alive()) return;
      [appts, charges, summary] = result;
    } catch (err) {
      if (seq !== request || !alive()) return;
      el('ag_sum').replaceChildren();
      el('ag_chg').replaceChildren();
      paint(el('ag_list'), html`<div class="note bad">${friendlyError(err)}</div>`);
      return;
    }
    drawList(); drawCharges(); drawSummary();
  }

  /** Un botón principal según el estado; lo demás, en «Más». */
  function rowActions(a) {
    const open = !['atendida', 'no_asistio', 'cancelada'].includes(a.status);
    const ars_ = a.payer_type === 'ars';
    const copay = ars_ && !['cancelada', 'no_asistio'].includes(a.status) ? html`<button class="btn sm" type="button" data-copay="${a.id}" title="Copago o diferencia cobrada al afiliado">Copago</button>` : '';
    // 5.57 · HCE firma: la cita atendida puede firmarse o revisarse como firmada.
    const sign = canOpen('#/firmar-encuentro', role) && a.status === 'atendida' ? html`<a class="btn sm${a.signed_at ? '' : ' primary'}" href="#/firmar-encuentro/${a.id}">${a.signed_at ? 'Ver encuentro firmado' : 'Firmar encuentro'}</a>` : '';
    if (!open) return (copay || sign) ? html`<div class="ag-act">${sign}${copay}</div>` : '';
    const enter = isVirtual(a) && validVisitLink(a.virtual_link);
    const main = a.status === 'programada' ? 'confirm' : a.status === 'confirmada' ? 'arrive' : 'attend';
    const cls = `btn sm ${enter ? '' : 'primary'}`;
    const confirmBtn = html`<button class="${cls}" type="button" data-st="confirmada" data-id="${a.id}">Confirmó</button>`;
    const arrive = (c) => html`<button class="${c}" type="button" data-st="en_espera" data-id="${a.id}" title="El paciente llegó">Llegó</button>`;
    const attend = (c) => html`<button class="${c}" type="button" data-attend="${a.id}">Atendido</button>`;
    const elig = html`<button class="btn sm" type="button" data-elig="${a.id}">${a.eligibility_status === 'verificada' ? 'Elegibilidad' : 'Verificar elegibilidad'}</button>`;
    const showArrive = main === 'confirm' && mem.date === todayISO();
    const arriveInMenu = main === 'confirm' && !showArrive;
    return html`<div class="ag-act">
      ${enter ? html`<a class="btn sm primary" href="${a.virtual_link}" target="_blank" rel="noopener noreferrer">Entrar a la consulta virtual</a>` : ''}
      ${main === 'confirm' ? confirmBtn : main === 'arrive' ? arrive(cls) : attend(cls)}
      ${showArrive ? arrive('btn sm') : ''}
      ${a.phone ? html`<button class="btn sm" type="button" data-wa="${a.id}" title="Recordar la cita por WhatsApp (abre WhatsApp con el mensaje listo)">WhatsApp</button>` : ''}
      ${ars_ && a.eligibility_status !== 'verificada' ? elig : ''}
      <details class="ag-more"><summary class="btn sm" aria-label="Más acciones de ${a.patient_name}">Más ▾</summary><div class="ag-menu">
        ${arriveInMenu ? arrive('btn sm') : ''}
        ${main !== 'attend' ? attend('btn sm') : ''}
        <button class="btn sm" type="button" data-edit="${a.id}">Editar</button>
        ${ars_ && a.eligibility_status === 'verificada' ? elig : ''}
        ${copay}
        ${canOpen('#/firmar-encuentro', role) && ['en_consulta', 'atendida'].includes(a.status) ? html`<a class="btn sm" href="#/firmar-encuentro/${a.id}">${a.signed_at ? 'Ver encuentro firmado' : 'Firmar encuentro'}</a>` : ''}
        <button class="btn sm" type="button" data-st="no_asistio" data-id="${a.id}">No vino</button>
        <button class="btn sm danger" type="button" data-st="cancelada" data-id="${a.id}">Cancelar cita</button></div></details>
    </div>`;
  }

  function drawList() {
    const closed = summary?.closing && !summary.closing.reopened_at;
    // 5.63 · Etapa 2 · Banner sticky: cuenta de citas ARS con elegibilidad pendiente del
    // día mostrado. No duplica #/verificacion (que mira el día siguiente); aquí el usuario
    // ve el conteo mientras opera la agenda y salta a verificar sin cambiar de pantalla.
    const openArs = (a) => a.payer_type === 'ars'
      && a.eligibility_status !== 'verificada'
      && !['cancelada', 'no_asistio', 'atendida'].includes(a.status);
    const pendCount = appts.filter(openArs).length;
    const pendingBanner = pendCount > 0
      ? html`<div class="note warn small" style="margin:0 0 10px"><b>${pendCount}</b> ${pendCount === 1 ? 'cita ARS de este día sin elegibilidad verificada' : 'citas ARS de este día sin elegibilidad verificada'}. <a href="#/verificacion">Verificar ahora</a></div>`
      : '';
    const active = appts.filter(a => a.status === 'en_consulta');
    const attended = appts.filter(a => a.status === 'atendida').length;
    const counts = html`<div class="ag-day-mobile ag-day-counts">
      <span>${appts.length} ${appts.length === 1 ? 'cita' : 'citas'}</span>
      <span>${active.length} en consulta</span><span>${attended} ${attended === 1 ? 'atendida' : 'atendidas'}</span>
    </div>`;
    // Se conserva la secuencia original del servicio para escritorio y las acciones por ID.
    const rows = active.length && window.matchMedia('(max-width:700px)').matches
      ? [...active, ...appts.filter(a => a.status !== 'en_consulta')] : appts;
    paint(el('ag_list'), appts.length ? html`${pendingBanner}${counts}<div>${rows.map((a) => { const [l, c] = APPT_STATUS[a.status] || [a.status, '']; return html`
      <div class="ag-row${a.status === 'en_consulta' ? ' ag-in-progress' : ''}" data-appt="${a.id}">
        <b class="mono">${hhmm(a.appointment_time)}</b>
        <div class="ag-info"><div class="t1">${a.patient_name} <span class="pill ${a.payer_type === 'privado' ? 'info' : ''}">${a.payer_type === 'privado' ? 'Privado' : a.ars?.name || 'ARS'}</span>
          ${isVirtual(a) ? html`<span class="pill info">Virtual</span>` : ''}
          ${a.payer_type === 'ars' ? html`<span class="pill ${(ELIG[a.eligibility_status] || ELIG.no_verificada)[1]}">${(ELIG[a.eligibility_status] || ELIG.no_verificada)[0]}</span>` : ''}</div>
          ${a.reason || a.member_number || a.phone || (a.payer_type === 'ars' && a.eligibility_reference) ? html`
            <button type="button" class="btn sm" data-appointment-info aria-expanded="false">Ver datos de cita</button>
            <div class="t2" data-appointment-details></div>` : ''}
          ${a.service_line_id ? html`<div class="t2"><a href="#/reclamaciones/${a.service_line_id}">Ver reclamación</a></div>` : ''}</div>
        <span class="pill ag-status ${c}">${l}</span>
        ${closed ? '' : rowActions(a)}
        ${closed && isVirtual(a) && validVisitLink(a.virtual_link) && !['cancelada', 'no_asistio'].includes(a.status) ? html`<div class="ag-act"><a class="btn sm" href="${a.virtual_link}" target="_blank" rel="noopener noreferrer">Entrar a la consulta virtual</a></div>` : ''}
      </div>`; })}</div>`
      : html`<p class="small muted">No hay citas para este día. Usa "Nueva cita" o "Paciente sin cita".</p>`);
  }

  function drawCharges() {
    const closed = summary?.closing && !summary.closing.reopened_at;
    const rows = charges.filter((c) => c.charge_date === mem.date || c.collected_on === mem.date);
    const pending = rows.filter(c => c.status === 'pendiente').length;
    el('ag_chg_brief').textContent = pending ? `${pending} por cobrar` : rows.length ? `${rows.length} ${rows.length === 1 ? 'registrado' : 'registrados'}` : 'Sin movimientos';
    paint(el('ag_chg'), rows.length ? html`<div class="list">${rows.map((c) => html`<div class="li"><div class="b">
        <div class="t1"><span class="mono">${c.folio}</span> · ${c.patient_name} · <b>${money(c.amount)}</b></div>
        <div class="t2">${c.service_name}${Number(c.discount) > 0 ? ` · descuento ${money(c.discount)} (${c.discount_reason})` : ''} · ${METHODS[c.payment_method] || c.payment_method}${c.reference ? ` · ${c.reference}` : ''}</div></div>
        <span class="pill ${c.status === 'cobrado' ? 'ok' : c.status === 'pendiente' ? 'warn' : 'bad'}">${c.status === 'cobrado' ? 'Cobrado' : c.status === 'pendiente' ? 'Pendiente' : 'Anulado'}</span>
        <button class="btn sm" data-receipt="${c.id}" title="Comprobante de pago para el paciente">Comprobante</button>
        ${!closed && c.status === 'pendiente' ? html`<button class="btn sm" data-collect="${c.id}">Cobrar</button>` : ''}
        ${!closed && c.status !== 'anulado' ? html`<button class="btn sm" data-void="${c.id}">Anular</button>` : ''}</div>`)}</div>`
      : html`<p class="small muted">Sin cobros a privados este día.</p>`);
  }

  function drawSummary() {
    const s = summary; if (!s) return;
    const ap = s.appointments || {}; const col = s.collected || {}; const cl = s.closing; const closed = cl && !cl.reopened_at;
    el('ag_sum_brief').textContent = closed ? 'Día cuadrado' : s.unregistered.length
      ? `${s.unregistered.length} sin registrar` : `Cobrado · ${money(col.total)}`;
    paint(el('ag_sum'), html`
      <dl class="kv">
        <dt>Citas</dt><dd>${ap.total} · atendidas ${ap.atendida} · no vinieron ${ap.no_asistio} · por atender ${ap.pendiente}</dd>
        <dt>Reclamaciones ARS del día</dt><dd>${s.ars_claims.count} · ${money(s.ars_claims.claimed)}</dd>
        ${s.copays && Number(s.copays.count) ? html`<dt>Copagos y diferencias ARS</dt><dd>${s.copays.count} · ${money(s.copays.amount)}${Number(s.copays.pending) ? html` · <span style="color:var(--warn)">pendiente ${money(s.copays.pending)}</span>` : ''}</dd>` : ''}
        <dt>Privados facturados</dt><dd>${s.private.count} · ${money(s.private.billed)}${Number(s.private.pending) ? html` · <span style="color:var(--warn)">pendiente ${money(s.private.pending)}</span>` : ''}</dd>
        <dt>Cobrado hoy</dt><dd><b>${money(col.total)}</b> · efectivo ${money(col.efectivo)} · tarjeta ${money(col.tarjeta)} · transferencia ${money(col.transferencia)}${Number(col.cheque) ? ` · cheque ${money(col.cheque)}` : ''}</dd>
      </dl>
      ${s.unregistered.length ? html`<div class="note warn small"><b>Atendidos sin registrar:</b> ${s.unregistered.map((u) => `${hhmm(u.time)} ${u.patient}`).join(' · ')}. Registra su reclamación o su cobro antes de cuadrar.</div>` : ''}
      ${closed ? html`<div class="note ok small">Día cuadrado el ${date(String(cl.closed_at).slice(0, 10))}${Object.values(cl.difference || {}).some((v) => Number(v)) ? html` · <b>con diferencia</b> (${Object.entries(cl.difference).filter(([, v]) => Number(v)).map(([k, v]) => `${METHODS[k]} ${money(v)}`).join(', ')}): ${cl.notes || ''}` : ' · sin diferencias'}</div>
        ${canReopen ? html`<button class="btn sm" id="ag_reopen">Reabrir el día</button>` : ''}`
        : html`<button class="btn primary" id="ag_close" ${mem.date > todayISO() ? 'disabled' : ''}>Cerrar el día (cuadre)</button>`}
      <p class="small muted">Los cobros a privados son control de caja del consultorio: no generan honorario SOFA.</p>`);
  }

  // ---------------------------------------------------------------- diálogos
  const backToScheduled = (a, day, time) => (day !== mem.date && ['confirmada', 'en_espera', 'en_consulta'].includes(a.status))
    || (time !== (a.appointment_time ? hhmm(a.appointment_time) : '') && a.status === 'confirmada');

  /** Horas libres del día elegido, y aviso cuando una cita existente se mueve. Si no se pueden consultar, la hora se escribe a mano.
   *  5.68 · Con `holdState` (solo en «Nueva cita»): al elegir una hora de los slots libres se reserva
   *  el cupo con TTL 15 min (motor `hold_appointment_slot`). Evita que dos usuarias (p. ej. dos
   *  secretarias en centros con turnos simultáneos) tomen el mismo cupo mientras capturan datos. */
  function bindSchedule(f, a, holdState = null) {
    const box_ = f.querySelector('#ap_slots'); const moved = f.querySelector('#ap_moved');
    const holdMsg = f.querySelector('#ap_hold');
    let seq = 0; let center = a.center_id;
    const warn = () => {
      if (!moved) return;
      const day = f.elements.date.value;
      const changed = day !== mem.date || f.elements.time.value !== (a.appointment_time ? hhmm(a.appointment_time) : '');
      // La elegibilidad vale para una fecha y una ARS (280): cambiar la hora no la anula.
      const recheck = a.payer_type === 'ars' && f.elements.payer.value === 'ars' && (day !== mem.date || f.elements.ars.value !== (a.ars_id || ''));
      moved.textContent = `${changed && backToScheduled(a, day, f.elements.time.value) ? 'La cita volverá a «Programada»: confírmela de nuevo con el paciente. ' : ''}${recheck ? 'La elegibilidad volverá a «sin verificar»: verifíquela de nuevo antes de atenderlo.' : ''}`;
      moved.hidden = !moved.textContent;
    };
    const load_ = async () => {
      const day = f.elements.date.value; const my = ++seq;
      paint(box_, html``);
      if (!day) return;
      try {
        if (!center) center = (await myAgendaScopes()).centers_by_provider?.[mem.provider]?.[0]?.id;
        if (!center) return;
        const data = await agendaWeek(mem.provider, center, day, 1);
        if (my !== seq || !(data.schedule || []).length) return;
        const free = freeSlots(data, day, a.id);
        paint(box_, free.length ? html`<span class="small muted">Horas libres:</span> ${free.map((t) => html`<button class="btn sm" type="button" data-slot="${t}">${t}</button>`)}`
          : html`<span class="small muted">Sin horas libres ese día según el horario. Puede escribir la hora.</span>`);
      } catch (err) { console.warn(err); }
    };
    const tryHoldSlot = async (slot) => {
      if (!holdState) { f.elements.time.value = slot; warn(); return; }
      const day = f.elements.date.value;
      // Si ya había un hold previo (eligió otra hora antes), lo liberamos.
      if (holdState.id) { const prev = holdState.id; holdState.id = null; releaseHeldSlot(prev).catch(() => {}); }
      if (holdMsg) { holdMsg.hidden = false; paint(holdMsg, html`<span class="small muted">Reservando cupo…</span>`); }
      try {
        if (!center) center = (await myAgendaScopes()).centers_by_provider?.[mem.provider]?.[0]?.id;
        const r = await holdAppointmentSlot({ provider: mem.provider, center: center || null, date: day, time: slot, duration: 30, ttl_seconds: 900 });
        holdState.id = r.hold_id; holdState.until = r.hold_until; holdState.center = center || null;
        f.elements.time.value = slot; warn();
        if (holdMsg) paint(holdMsg, html`<div class="note ok small">Cupo reservado por 15 minutos mientras captura los datos del paciente.</div>`);
      } catch (err) {
        // 23P01 = solapamiento (otra secretaria/médico lo tomó entre la carga de slots y el click).
        // No fijamos la hora: obligamos a elegir otro slot o escribir manualmente.
        if (holdMsg) paint(holdMsg, html`<div class="note bad small">${friendlyError(err)}</div>`);
        load_();   // refrescar los slots libres: el cupo ya no está disponible
      }
    };
    box_.addEventListener('click', (e) => { const b = e.target.closest('[data-slot]'); if (b) { tryHoldSlot(b.dataset.slot); } });
    f.elements.date.addEventListener('change', load_);
    f.addEventListener('change', warn);
    load_();
  }

  const apptDialog = (a = {}, walkIn = false, holdState = null) => formDialog({
    title: a.id ? 'Editar cita' : walkIn ? 'Paciente sin cita' : 'Nueva cita', submitLabel: 'Guardar', wide: true,
    body: html`<div class="form-grid">
      ${walkIn ? '' : html`<div class="field"><label for="ap_d">Fecha *</label><input id="ap_d" name="date" type="date" value="${mem.date}"></div>`}
      <div class="field"><label for="ap_t">Hora</label><input id="ap_t" name="time" type="time" value="${a.appointment_time ? hhmm(a.appointment_time) : walkIn ? new Date().toTimeString().slice(0, 5) : ''}"></div>
      ${walkIn ? '' : html`<div id="ap_slots" class="ag-slots" style="grid-column:1/-1"></div>`}
      ${holdState && !walkIn ? html`<div id="ap_hold" style="grid-column:1/-1" role="status" aria-live="polite" hidden></div>` : ''}
      ${a.id ? html`<div id="ap_moved" class="note warn small" style="grid-column:1/-1" role="status" hidden></div>` : ''}
      <div class="field"><label for="ap_pay">Paga con *</label><select id="ap_pay" name="payer">${opt('ars', 'ARS (seguro)', a.payer_type || 'ars')}${opt('privado', 'Privado', a.payer_type)}</select></div>
      <div class="field" style="grid-column:1/-1"><label for="ap_n">Paciente *</label><input id="ap_n" name="patient" maxlength="150" value="${a.patient_name || ''}"></div>
      <div class="field"><label for="ap_ars">ARS</label><select id="ap_ars" name="ars"><option value="">Seleccione…</option>${ars.map((x) => opt(x.id, x.name, a.ars_id))}</select></div>
      <div class="field"><label for="ap_nss">NSS / afiliado</label><input id="ap_nss" name="member" maxlength="40" value="${a.member_number || ''}"></div>
      <div class="field"><label for="ap_aut">Autorización</label><input id="ap_aut" name="authorization" maxlength="60" value="${a.authorization_number || ''}"></div>
      <div id="ap_prevalidate" style="grid-column:1/-1" role="status" aria-live="polite" hidden></div>
      <div class="field"><label for="ap_doc">Cédula</label><input id="ap_doc" name="doc" maxlength="20" inputmode="numeric" value="${a.patient_doc || ''}"></div>
      <div class="field"><label for="ap_ph">Teléfono</label><input id="ap_ph" name="phone" maxlength="20" inputmode="tel" value="${a.phone || ''}"></div><div id="ap_global" style="grid-column:1/-1"></div>
      <div class="field"><label for="ap_r">Motivo</label><input id="ap_r" name="reason" maxlength="200" value="${a.reason || ''}"></div>${visitFields(a)}</div>`,
    onOpen: (f) => {
      const sync = () => { const ars_ = f.elements.payer.value === 'ars'; ['ars', 'member', 'authorization'].forEach((k) => { f.elements[k].disabled = !ars_; }); };
      f.elements.payer.addEventListener('change', sync); sync();
      bindVisitFields(f);
      if (!walkIn) bindSchedule(f, a, holdState);
      // 5.63 · Etapa 2 · Pre-validación administrativa al vuelo. Nunca bloquea el guardar:
      // sólo pinta advertencias. Se dispara en cambios de ARS/fecha/pagador con debounce
      // ligero para no bombardear la RPC.
      const preBox = f.querySelector('#ap_prevalidate');
      const SEV_CLASS = { warn: 'warn', error: 'bad', info: 'info' };
      const orgIdForMem = () => providers.find((p) => p.id === mem.provider)?.organization_id || null;
      let preSeq = 0; let preTimer = 0;
      const runPrevalidate = async () => {
        if (preTimer) clearTimeout(preTimer);
        preTimer = setTimeout(async () => {
          const my = ++preSeq;
          const payer = f.elements.payer.value;
          const ars_ = f.elements.ars.value;
          const dayForPrevalidate = walkIn ? mem.date : f.elements.date.value;
          const org = orgIdForMem();
          if (payer !== 'ars' || !ars_ || !org || !dayForPrevalidate || !mem.provider) {
            if (preBox) { preBox.hidden = true; paint(preBox, html``); }
            return;
          }
          try {
            const r = await prevalidateArsBooking({ org, provider: mem.provider, ars: ars_, date: dayForPrevalidate });
            if (my !== preSeq) return;
            const issues = Array.isArray(r?.issues) ? r.issues : [];
            if (!issues.length) {
              preBox.hidden = true; paint(preBox, html``);
              return;
            }
            preBox.hidden = false;
            paint(preBox, html`<div class="note warn small"><b>Advertencias antes de guardar</b> (la cita se puede guardar igual):<ul style="margin:6px 0 0 18px;padding:0">${issues.map((it) => html`<li><span class="pill ${SEV_CLASS[it.severity] || 'warn'}">${it.code}</span> ${it.message}</li>`)}</ul></div>`);
          } catch (err) {
            if (my !== preSeq) return;
            // 42501 / 22023: guardia dura. No contaminamos el formulario con el error:
            // el guardar lo detectará cuando corresponda. Sólo escondemos el banner.
            if (preBox) { preBox.hidden = true; paint(preBox, html``); }
          }
        }, 300);
      };
      f.elements.ars.addEventListener('change', runPrevalidate);
      f.elements.payer.addEventListener('change', runPrevalidate);
      if (!walkIn && f.elements.date) f.elements.date.addEventListener('change', runPrevalidate);
      runPrevalidate();
      const matchBox = f.querySelector('#ap_global');
      let seq = 0;
      const invalidateLookup = () => {
        seq += 1;
        matchBox.replaceChildren();
      };
      const checkUniversal = async () => {
        invalidateLookup();
        const my = seq;
        const ced=f.elements.doc.value.trim(), nss=f.elements.member.value.trim();
        if(!ced&&!nss) return;
        try{
          const { rpc } = await import('../services/iter18.js');
          const r=await rpc('global_patient_lookup',{p_cedula:ced||null,p_nss:nss||null,p_name:f.elements.patient.value.trim()||null,p_birth:null,p_phone:f.elements.phone.value.trim()||null});
          if(my!==seq)return;
          if(r?.match==='exact'&&r.patient){
            paint(matchBox,html`<div class="note info"><b>Paciente encontrado:</b> ${r.patient.full_name}. Se compartirán solo datos administrativos; esta cita conservará motivo, autorización y datos médicos propios.
              <div class="toolbar" style="margin-top:6px"><button class="btn sm" type="button" data-use-global>Usar datos del paciente</button></div></div>`);
            matchBox.querySelector('[data-use-global]')?.addEventListener('click',async()=>{
              if (my !== seq) return;
              f.elements.patient.value=r.patient.full_name||f.elements.patient.value;
              f.elements.doc.value=r.patient.cedula||f.elements.doc.value;
              f.elements.member.value=r.patient.nss||r.patient.member_number||f.elements.member.value;
              f.elements.phone.value=r.patient.phone||f.elements.phone.value;
              if(f.elements.modality.value!=='virtual'&&r.patient.ars_id&&ars.some((x)=>x.id===r.patient.ars_id)){f.elements.payer.value='ars';f.elements.ars.value=r.patient.ars_id;sync();}
              const orgId=providers.find((p)=>p.id===mem.provider)?.organization_id;
              if(orgId) await rpc('attach_global_patient',{p_global:r.patient.id,p_org:orgId});
              if (my !== seq) return;
              paint(matchBox,html`<div class="note ok">Datos administrativos cargados. La cita sigue siendo nueva e independiente.</div>`);
            });
          } else if(r?.match==='conflict') paint(matchBox,html`<div class="note bad">La cédula y el NSS no corresponden al mismo registro. Revise antes de guardar.</div>`);
          else paint(matchBox,html``);
        } catch (_) {
          if (my === seq) matchBox.replaceChildren();
        }
      };
      for (const input of [f.elements.doc, f.elements.member]) {
        input.addEventListener('input', invalidateLookup);
        input.addEventListener('change', checkUniversal);
      }
    },
    onSubmit: async (d, f) => {
      if ((d.patient || '').trim().length < 3) { fieldError(f.elements.patient, 'Mínimo 3 caracteres'); return false; }
      if (d.payer === 'ars' && !d.ars) { fieldError(f.elements.ars, 'Seleccione la ARS o marque Privado'); return false; }
      if (d.modality === 'virtual' && (d.link || '').trim() && !validVisitLink(d.link.trim())) { fieldError(f.elements.link, 'Pegue el enlace completo, empezando por https://'); return false; }
      const day = walkIn ? mem.date : d.date;
      if (!day) { fieldError(f.elements.date, 'Indique la fecha de la cita'); return false; }
      // 5.68 · Si hay hold activo (nueva cita, slot elegido): promueve el hold a cita programada
      // dentro de la misma transacción (confirm_held_appointment). El hold desaparece en el acto;
      // no hay que liberarlo afuera. Si el hold expiró, el RPC devuelve error 22023 y el diálogo
      // lo muestra. Si el usuario escribió la hora a mano (sin pasar por los slots), holdState.id
      // es null y caemos a saveAppointment como antes.
      if (holdState?.id && !a.id) {
        try {
          await confirmHeldAppointment(holdState.id, { patient_name: d.patient.trim(), patient_doc: d.doc, phone: d.phone, authorization: d.authorization, reason: d.reason });
          holdState.id = null;   // confirmado: ya no hay nada que liberar
          return true;
        } catch (err) {
          // Cualquier error del confirm (expiró, perdió el cupo, falta sesión) sale al catch
          // genérico del formDialog y repinta el mensaje al pie del formulario.
          holdState.id = null;   // el hold ya no vale: el llamador externo tampoco debe liberar
          throw err;
        }
      }
      const id = await saveAppointment({ modality: d.modality, link: d.link, id: a.id, provider: mem.provider, date: day, time: d.time, patient: d.patient.trim(), doc: d.doc, member: d.member, phone: d.phone, payer: d.payer, ars: d.ars, authorization: d.authorization, reason: d.reason });
      if (walkIn) await setAppointmentStatus(id, 'en_espera');
      // Una cita movida ya no está confirmada: hay que volver a confirmarla.
      if (a.id && backToScheduled(a, day, d.time)) await setAppointmentStatus(id, 'programada');
      if (a.id && day !== mem.date) toast(`Cita movida al ${date(day)}`, 'ok');
      return true;
    }
  });

  async function chargeDialog(a = null) {
    const services = await privateServices(mem.provider, mem.date);
    if (!services.length) { toast('Este médico no tiene tarifas privadas vigentes. Configúralas en "Tarifas privadas".', 'bad'); return false; }
    return formDialog({
      title: a ? `Cobro · ${a.patient_name}` : 'Cobro a paciente privado', submitLabel: 'Registrar cobro', wide: true,
      body: html`<div class="form-grid">
        ${a ? '' : html`<div class="field" style="grid-column:1/-1"><label for="ch_n">Paciente *</label><input id="ch_n" name="patient" maxlength="150"></div>`}
        <div class="field" style="grid-column:1/-1"><label for="ch_s">Servicio *</label><select id="ch_s" name="procedure">${services.map((s) => opt(s.procedure_id, `${s.name} · ${money(s.amount)}`))}</select></div>
        <div class="field"><label for="ch_q">Cantidad</label><input id="ch_q" name="quantity" type="number" min="1" max="99" value="1"></div>
        <div class="field"><label for="ch_m">Forma de pago *</label><select id="ch_m" name="method">${Object.entries(METHODS).map(([k, l]) => opt(k, l, 'efectivo'))}</select></div>
        <div class="field"><label for="ch_ref">Referencia</label><input id="ch_ref" name="reference" maxlength="60" placeholder="Voucher, transferencia o cheque"></div>
        <div class="field"><label for="ch_dc">Descuento (RD$)</label><input id="ch_dc" name="discount" type="number" min="0" step="0.01" value="0"></div>
        <div class="field" style="grid-column:1/-1"><label for="ch_dr">Motivo del descuento</label><input id="ch_dr" name="discountReason" maxlength="200"></div></div>
        <p id="ch_tot" class="small" aria-live="polite"></p>`,
      onOpen: (f) => {
        const upd = () => { const s = services.find((x) => x.procedure_id === f.elements.procedure.value); const t = (s?.amount || 0) * Number(f.elements.quantity.value || 1) - Number(f.elements.discount.value || 0);
          paint(f.querySelector('#ch_tot'), html`Total a cobrar: <b>${money(t)}</b>`); f.elements.reference.disabled = ['efectivo', 'pendiente'].includes(f.elements.method.value); };
        f.addEventListener('input', upd); f.addEventListener('change', upd); upd();
      },
      onSubmit: async (d, f) => {
        if (!a && (d.patient || '').trim().length < 3) { fieldError(f.elements.patient, 'Indique el paciente'); return false; }
        if (['tarjeta', 'transferencia', 'cheque'].includes(d.method) && (d.reference || '').trim().length < 3) { fieldError(f.elements.reference, 'Indique la referencia'); return false; }
        if (Number(d.discount) > 0 && (d.discountReason || '').trim().length < 5) { fieldError(f.elements.discountReason, 'Indique el motivo del descuento'); return false; }
        return registerPrivateCharge({ provider: mem.provider, date: mem.date, patient: a ? a.patient_name : d.patient.trim(), doc: a?.patient_doc, procedure: d.procedure, quantity: Number(d.quantity || 1),
          method: d.method, reference: d.reference, discount: d.discount, discountReason: d.discountReason, appointment: a?.id || null });
      }
    });
  }

  // ---------------------------------------------------------------- eventos
  box.querySelectorAll('.ag-day-cash > button').forEach(button => {
    button.addEventListener('click', () => button.setAttribute('aria-expanded', String(button.getAttribute('aria-expanded') !== 'true')));
  });
  function shiftDay(step) {
    const input = el('ag_d');
    input.value = mem.date;
    input.stepUp(step);
    input.dispatchEvent(new Event('change'));
  }
  el('ag_prev').addEventListener('click', () => shiftDay(-1));
  el('ag_next').addEventListener('click', () => shiftDay(1));
  el('ag_p')?.addEventListener('change', (e) => { mem.provider = e.target.value; load(); });
  el('ag_d').addEventListener('change', (e) => { mem.date = e.target.value || todayISO(); load(); });
  el('ag_new').addEventListener('click', () => busy(el('ag_new'), async () => {
    // 5.68 · Motor de hold para evitar la doble reserva.
    const holdState = { id: null, until: null, center: null };
    try {
      const ok = await apptDialog({}, false, holdState);
      if (ok) { toast('Cita agendada', 'ok'); load(); }
      // Si el usuario cancela (null) o algún otro error deja un hold vivo, lo liberamos
      // en el acto. El cron app.release_expired_holds barrería en 15 min; aquí es inmediato.
      else if (holdState.id) releaseHeldSlot(holdState.id).catch(() => {});
    } catch (err) {
      if (holdState.id) releaseHeldSlot(holdState.id).catch(() => {});
      toast(friendlyError(err), 'bad');
    }
  }));
  el('ag_walk').addEventListener('click', () => busy(el('ag_walk'), async () => { try { if (await apptDialog({}, true)) { toast('Paciente en espera', 'ok'); load(); } } catch (err) { toast(friendlyError(err), 'bad'); } }));
  box.addEventListener('click', async (e) => {
    const b = e.target.closest('button'); if (!b) return;
    try {
      // Los detalles no se insertan en el DOM hasta que se solicitan. Solo una cita a la vez.
      if (b.hasAttribute('data-appointment-info')) {
        const row = b.closest('[data-appt]');
        const a = appts.find((x) => String(x.id) === row.dataset.appt);
        const expand = b.getAttribute('aria-expanded') !== 'true';
        for (const open of el('ag_list').querySelectorAll('[data-appointment-info][aria-expanded="true"]')) {
          $('[data-appointment-details]', open.closest('[data-appt]')).replaceChildren();
          open.setAttribute('aria-expanded', 'false');
          open.textContent = 'Ver datos de cita';
        }
        if (!expand || !a) return;
        paint($('[data-appointment-details]', row), html`
          ${a.reason ? html`<div>Motivo · ${a.reason}</div>` : ''}
          ${a.member_number ? html`<div>NSS ${a.member_number}</div>` : ''}
          ${a.phone ? html`<div><a href="tel:${a.phone}">${a.phone}</a></div>` : ''}
          ${a.payer_type === 'ars' && a.eligibility_reference ? html`<div>${ELIG_SRC[a.eligibility_source] || 'Elegibilidad'} · ${a.eligibility_reference}</div>` : ''}`);
        b.setAttribute('aria-expanded', 'true');
        b.textContent = 'Ocultar datos de cita';
        return;
      }
      if (b.dataset.wa) { const a = appts.find((x) => x.id === b.dataset.wa); if (a) openWhatsApp(a, providers.find((p) => p.id === mem.provider)); }
      else if (b.dataset.st) { await setAppointmentStatus(b.dataset.id, b.dataset.st); toast('Cita actualizada', 'ok'); load(); }
      else if (b.dataset.edit) { if (await apptDialog(appts.find((a) => a.id === b.dataset.edit))) { toast('Cita actualizada', 'ok'); load(); } }
      else if (b.dataset.attend) {
        const a = appts.find((x) => x.id === b.dataset.attend);
        if (a.payer_type === 'ars') {
          if (a.eligibility_status !== 'verificada' && !(await confirmDialog('Elegibilidad sin verificar', a.eligibility_status === 'no_elegible' ? 'Este afiliado se marcó como NO elegible: la ARS rechazará la reclamación completa. ¿Registrar de todos modos?' : 'No se ha verificado la elegibilidad del afiliado para hoy. Si no está activo, la ARS glosará el 100 % del servicio. ¿Continuar?', 'Continuar'))) return;
          location.hash = `#/captura/cita-${a.id}`; return;
        }   // la Captura rápida se abre prellenada y cierra la cita al guardar
        if (await chargeDialog(a)) { toast('Cobro registrado · cita atendida', 'ok'); load(); }
      } else if (b.dataset.elig) {
        const a = appts.find((x) => x.id === b.dataset.elig);
        const r = await formDialog({ title: `Elegibilidad · ${a.patient_name}`, submitLabel: 'Guardar verificación',
          body: html`<p class="small">Verifica en el portal de ${a.ars?.name || 'la ARS'} o en la consulta de afiliación que el afiliado está activo hoy y tiene cobertura para el servicio.</p>
            <div class="form-grid"><div class="field"><label for="el_s">Resultado *</label><select id="el_s" name="status">${opt('verificada', 'Elegible (activo y con cobertura)', a.eligibility_status)}${opt('no_elegible', 'No elegible', a.eligibility_status)}</select></div>
            <div class="field"><label for="el_f">Dónde se verificó *</label><select id="el_f" name="source">${Object.entries(ELIG_SRC).map(([k, l]) => opt(k, l, a.eligibility_source || 'portal_ars'))}</select></div>
            <div class="field"><label for="el_r">Referencia *</label><input id="el_r" name="reference" maxlength="80" value="${a.eligibility_reference || ''}" placeholder="No. de confirmación o captura"></div>
            <div class="field"><label for="el_d">Fecha de la autorización</label><input id="el_d" name="authdate" type="date" max="${todayISO()}" value="${a.authorization_date || ''}"></div></div>`,
          onSubmit: async (d, f) => { if ((d.reference || '').trim().length < 3) { fieldError(f.elements.reference, 'Indique la referencia'); return false; } return setEligibility(a.id, d.status, d.source, d.reference.trim(), d.authdate || null); } });
        if (r) { toast('Elegibilidad registrada', 'ok'); load(); }
      } else if (b.dataset.copay) {
        const a = appts.find((x) => x.id === b.dataset.copay);
        const id = await formDialog({ title: `Cobro al afiliado · ${a.patient_name}`, submitLabel: 'Registrar cobro',
          body: html`<div class="form-grid"><div class="field"><label for="cp_t">Tipo *</label><select id="cp_t" name="type">${opt('copago', 'Copago')}${opt('diferencia', 'Diferencia no cubierta por la ARS')}</select></div>
            <div class="field"><label for="cp_a">Monto (RD$) *</label><input id="cp_a" name="amount" type="number" min="0.01" step="0.01"></div>
            <div class="field"><label for="cp_m">Forma de pago *</label><select id="cp_m" name="method">${Object.entries(METHODS).map(([k, l]) => opt(k, l, 'efectivo'))}</select></div>
            <div class="field"><label for="cp_r">Referencia</label><input id="cp_r" name="reference" maxlength="60"></div>
            <div class="field" style="grid-column:1/-1"><label for="cp_n">Motivo de la diferencia</label><input id="cp_n" name="note" maxlength="150" placeholder="Material o servicio no cubierto por el plan"></div></div>
            <p class="small muted">Se entrega comprobante al afiliado (Circular SISALRIL 002957). Una disputa con la ARS no se cobra al afiliado.</p>`,
          onSubmit: async (d, f) => {
            if (!(Number(d.amount) > 0)) { fieldError(f.elements.amount, 'Indique el monto'); return false; }
            if (['tarjeta', 'transferencia', 'cheque'].includes(d.method) && (d.reference || '').trim().length < 3) { fieldError(f.elements.reference, 'Indique la referencia'); return false; }
            if (d.type === 'diferencia' && (d.note || '').trim().length < 5) { fieldError(f.elements.note, 'Explique la diferencia'); return false; }
            return registerCopay(a.id, d.type, d.amount, d.method, d.reference, d.note);
          } });
        if (id) {
          toast('Cobro registrado', 'ok'); load();
          if (await confirmDialog('Comprobante de pago', '¿Descargar el comprobante para entregarlo al afiliado?', 'Descargar')) {
            const { downloadReceiptPdf } = await import('../utils/pdf-invoice.js'); await downloadReceiptPdf(await receiptDocument(id));
          }
        }
      } else if (b.dataset.receipt) {
        b.disabled = true;
        try { const { downloadReceiptPdf } = await import('../utils/pdf-invoice.js'); toast(`Descargado ${await downloadReceiptPdf(await receiptDocument(b.dataset.receipt))}`, 'ok'); }
        finally { b.disabled = false; }
      } else if (b.dataset.collect) {
        const r = await formDialog({ title: 'Cobrar saldo pendiente', submitLabel: 'Cobrar',
          body: html`<div class="field"><label for="co_m">Forma de pago</label><select id="co_m" name="method">${['efectivo', 'tarjeta', 'transferencia', 'cheque'].map((k) => opt(k, METHODS[k], 'efectivo'))}</select></div>
            <div class="field"><label for="co_r">Referencia</label><input id="co_r" name="reference" maxlength="60"></div>`,
          onSubmit: async (d, f) => { if (d.method !== 'efectivo' && (d.reference || '').trim().length < 3) { fieldError(f.elements.reference, 'Indique la referencia'); return false; } return collectPrivateCharge(b.dataset.collect, d.method, d.reference); } });
        if (r) { toast('Cobrado', 'ok'); load(); }
      } else if (b.dataset.void) {
        const r = await formDialog({ title: 'Anular cobro', submitLabel: 'Anular',
          body: html`<div class="field"><label for="vo_r">Motivo (mínimo 10 caracteres) *</label><textarea id="vo_r" name="reason" rows="2" class="input"></textarea></div>`,
          onSubmit: async (d, f) => { if ((d.reason || '').trim().length < 10) { fieldError(f.elements.reason, 'Mínimo 10 caracteres'); return false; } return voidPrivateCharge(b.dataset.void, d.reason.trim()); } });
        if (r) { toast('Cobro anulado', 'ok'); load(); }
      } else if (b.id === 'ag_close') {
        const col = summary.collected;
        const r = await formDialog({ title: `Cuadre del ${date(mem.date)}`, submitLabel: 'Cerrar el día', wide: true,
          body: html`<p class="small">Cuenta el dinero y los comprobantes y escribe lo que hay realmente. El sistema lo compara con lo registrado.</p>
            <div class="table-wrap"><table class="t"><thead><tr><th>Método</th><th class="n">Registrado</th><th class="n">Contado</th></tr></thead><tbody>
            ${['efectivo', 'tarjeta', 'transferencia', 'cheque'].map((k) => html`<tr><td>${METHODS[k]}</td><td class="n">${money(col[k])}</td>
              <td class="n"><label class="sr-only" for="cu_${k}">Contado ${METHODS[k]}</label><input id="cu_${k}" name="${k}" type="number" step="0.01" min="0" value="${Number(col[k]).toFixed(2)}" style="width:130px;text-align:right"></td></tr>`)}</tbody></table></div>
            <p id="cu_dif" class="small" aria-live="polite"></p>
            <div class="field"><label for="cu_n">Notas (obligatorio si hay diferencia)</label><textarea id="cu_n" name="notes" rows="2" class="input"></textarea></div>`,
          onOpen: (f) => { const u = () => { const d = ['efectivo', 'tarjeta', 'transferencia', 'cheque'].reduce((t, k) => t + (Number(f.elements[k].value || 0) - Number(col[k])), 0);
            f.querySelector('#cu_dif').innerHTML = Math.abs(d) < 0.005 ? '<span style="color:var(--ok)">Cuadra con lo registrado</span>' : `<span style="color:var(--bad)">Diferencia total ${money(d)}</span>`; }; f.addEventListener('input', u); u(); },
          onSubmit: async (d, f) => {
            const counted = Object.fromEntries(['efectivo', 'tarjeta', 'transferencia', 'cheque'].map((k) => [k, Number(d[k] || 0)]));
            const diff = Object.keys(counted).some((k) => Math.abs(counted[k] - Number(col[k])) > 0.005);
            if (diff && (d.notes || '').trim().length < 10) { fieldError(f.elements.notes, 'Explica la diferencia (mínimo 10 caracteres)'); return false; }
            return closeDay(mem.provider, mem.date, counted, d.notes);
          } });
        if (r) { toast('Día cuadrado', 'ok'); load(); }
      } else if (b.id === 'ag_reopen') {
        const r = await formDialog({ title: 'Reabrir el día', submitLabel: 'Reabrir',
          body: html`<div class="field"><label for="re_r">Motivo (mínimo 10 caracteres) *</label><textarea id="re_r" name="reason" rows="2" class="input"></textarea></div>`,
          onSubmit: async (d, f) => { if ((d.reason || '').trim().length < 10) { fieldError(f.elements.reason, 'Mínimo 10 caracteres'); return false; } return reopenDay(summary.closing.id, d.reason.trim()); } });
        if (r) { toast('Día reabierto', 'ok'); load(); }
      }
    } catch (err) { toast(friendlyError(err), 'bad'); }
  });
  load();
  return { reload: load };
}

