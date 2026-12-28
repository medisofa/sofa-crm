/** Flujo del consultorio. Conserva las transiciones de Agenda y el cierre mediante captura/cobro. */
import { html, render as paint, $, raw } from '../utils/dom.js';
import { toast, friendlyError, loadingView, emptyView, formDialog, busy } from '../utils/ui.js';
import { todayISO } from '../utils/formatters.js';
import { captureProviders } from '../services/claims.js';
import { setAppointmentStatus, callAppointmentIn, flowBoard } from '../services/consultorio.js';
import { agendaNavigation, AGENDA_WORKSPACE_ENABLED as unified } from '../utils/agenda-navigation.js';
import { agendaContext, scopeAgendaMemory } from '../utils/agenda-context.js';

const REFRESH_MS = 25000;
const COLS = [
  { key: 'agendados', title: 'Agendados', empty: 'Sin pacientes agendados', match: (a) => a.status === 'programada' },
  { key: 'confirmados', title: 'Confirmados', empty: 'Sin pacientes confirmados', match: (a) => a.status === 'confirmada' },
  { key: 'esperando', title: 'En sala', empty: 'Nadie en sala de espera', match: (a) => a.status === 'en_espera' },
  { key: 'consulta', title: 'En consulta', empty: 'Ninguna consulta en curso', match: (a) => a.status === 'en_consulta' },
  { key: 'atendido', title: 'Atendidos', empty: 'Sin atenciones registradas', match: (a) => a.status === 'atendida' && !a.billed },
  ...(unified ? [{ key: 'no-asistio', title: 'No asistió', empty: 'Sin ausencias', match: a => a.status === 'no_asistio' }] : []),
  { key: 'facturada', title: 'Facturada', empty: 'Sin citas facturadas', match: (a) => a.status === 'atendida' && a.billed }
];
const mem = { org: '', date: '' };
const rdDate = new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Santo_Domingo', year: 'numeric', month: '2-digit', day: '2-digit' });
let dispose = () => {};

function elapsed(iso, selectedDate) {
  if (!iso || selectedDate !== todayISO()) return '';
  const start = new Date(iso); const delta = Date.now() - start.getTime();
  if (!Number.isFinite(delta) || delta < 0) return '';
  if (rdDate.format(start) !== selectedDate) return 'Inicio registrado en fecha anterior';
  const minutes = Math.floor(delta / 60000);
  return minutes < 60 ? `${minutes} min` : `${Math.floor(minutes / 60)} h ${minutes % 60} min`;
}

export async function render(main, ctx) {
  dispose();
  // 5.68 · Reinicia org/fecha al cambiar de identidad, para que no quede un filtro antiguo.
  scopeAgendaMemory(mem, ctx, { org: '', date: '' });
  paint(main, html`<div class="patient-flow"><div class="page-head"><div class="t"><h2>${ctx.role === 'client' ? 'Plan del día' : 'Flujo de pacientes'}</h2><p>Del registro a la atención, con el estado de cada paciente a la vista.</p></div></div>${agendaNavigation(ctx.role, 'flujo-pacientes')}<div id="fp"></div></div>`);
  return renderBoard($('#fp', main), ctx);
}

async function renderBoard(box, ctx) {
  paint(box, loadingView(3));
  let stopped = false; let timer = null; let request = 0; let rows = [];
  const mobile = window.matchMedia('(max-width: 599px)');
  const onLayoutChange = () => { if (!stopped && box.isConnected) paintRows(); };
  const stop = () => { mobile.removeEventListener('change', onLayoutChange); stopped = true; request += 1; clearTimeout(timer); window.removeEventListener('hashchange', stop); };
  dispose = stop; window.addEventListener('hashchange', stop, { once: true });
  let providers;
  try { providers = await captureProviders(); }
  catch (err) { if (!stopped && document.body.contains(box)) paint(box, html`<div class="note bad" role="alert">${friendlyError(err)}</div>`); stop(); return; }
  if (stopped || !document.body.contains(box)) { stop(); return; }
  if (!providers.length) { paint(box, emptyView('Sin médicos', ctx.role === 'client' ? 'No tiene médicos registrados.' : 'Su usuario todavía no tiene médicos asignados.')); stop(); return; }
  const orgs = [...new Map(providers.map((p) => [p.organization_id, p.organizations?.legal_name || 'Consultorio'])).entries()];
  const shared = unified ? agendaContext(ctx) : {};
  if (shared.org) mem.org = shared.org;
  if (shared.date) mem.date = shared.date;
  const scopedProviders = () => providers.filter(p => p.organization_id === mem.org);
  if (!orgs.some(([id]) => id === mem.org)) mem.org = orgs[0][0];
  mem.date = mem.date || todayISO();
  const readOnly = !!ctx.viewAs;
  paint(box, html`<section class="flow-controls" aria-label="Filtros del flujo de pacientes">
    <button class="btn" id="fp-filter-toggle" type="button" aria-expanded="false" aria-controls="fp-filters"><span id="fp-filter-context"></span>Filtros</button>
    <div id="fp-filters">
    <div class="flow-field"><label for="fp-org">Consultorio</label><select id="fp-org" ${orgs.length === 1 ? raw('disabled') : ''}>${orgs.map(([id, name]) => html`<option value="${id}" ${id === mem.org ? raw('selected') : ''}>${name}</option>`)}</select></div>
    <div class="flow-field"><label for="fp-date">Fecha de atención</label><input id="fp-date" type="date" value="${mem.date}"></div>
    ${unified ? html`<div class="flow-field"><label for="fp-provider">Médico</label><select id="fp-provider"></select></div>` : ''}
    </div>
    <div class="flow-field flow-search"><label for="fp-search">Buscar en este día</label><input id="fp-search" type="search" placeholder="Paciente, médico o servicio" autocomplete="off"></div>
    <button class="btn" id="fp-refresh" type="button">Actualizar</button>
    <div class="flow-update"><span>Actualización automática cada 25 s</span><span id="fp-updated" role="status">Cargando pacientes…</span></div>
  </section>${readOnly ? html`<p class="note">Modo soporte: consulta de solo lectura.</p>` : ''}<div id="fp-error" role="alert"></div><p id="fp-summary" class="flow-summary" role="status"></p><div id="fp-board"></div><p class="flow-footnote">La cita pasa a «Facturada» al registrar el cobro privado en Agenda. Las reclamaciones ARS se reflejarán en una versión futura.</p>`);
  const normal = (s) => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
  function syncProvider() {
    if (!unified) return;
    const select = $('#fp-provider', box);
    select.replaceChildren(new Option('Todos', ''), ...scopedProviders().map(p => new Option(p.full_name, p.id)));
    select.value = scopedProviders().some(p => p.id === shared.provider) ? shared.provider : '';
    Object.assign(shared, { provider: select.value, org: mem.org, date: mem.date });
  }
  syncProvider();
  const toggle = $('#fp-filter-toggle', box);
  toggle.addEventListener('click', () => {
    toggle.setAttribute('aria-expanded', String(toggle.getAttribute('aria-expanded') !== 'true'));
  });
  function displayFilters() {
    const org = $('#fp-org', box).selectedOptions[0]?.textContent;
    const doctor = shared.provider ? $('#fp-provider', box)?.selectedOptions[0]?.textContent : '';
    const date = mem.date.split('-').reverse().join('/');
    paint($('#fp-filter-context', box), html`${unified ? doctor || 'Todos los médicos' : org}<small>${unified ? org + ' · ' : ''}${date}</small>`);
  }
  displayFilters();
  const paintRows = () => {
    const q = normal($('#fp-search', box).value.trim());
    const visible = unified && shared.provider ? rows.filter(a => a.provider_id === shared.provider) : rows;
    const filtered = visible.filter((a) => !q || normal(`${a.patient} ${a.doctor} ${a.type || ''}`).includes(q));
    const total = visible.filter((a) => COLS.some((c) => c.match(a))).length;
    const shown = filtered.filter((a) => COLS.some((c) => c.match(a))).length;
    const count = q ? `${shown} de ${total}` : total;
    const period = mobile.matches ? '' : ` en el flujo${mem.date === todayISO() ? ' de hoy' : ' de la fecha seleccionada'}`;
    $('#fp-summary', box).textContent = `${count} ${total === 1 ? 'paciente' : 'pacientes'}${period}${q && !shown ? ' · Sin coincidencias para esta búsqueda' : ''}.`;
    const board = $('#fp-board', box);
    const groups = COLS.map(c => ({ c, items: filtered.filter(c.match) }));
    // Mantener el orden clínico entre estados con pacientes y el orden de lectura del teclado.
    if (mobile.matches) groups.sort((a, b) => Number(!a.items.length) - Number(!b.items.length));
    const opened = new Set([...board.querySelectorAll('details[open]')].map(el => el.id));
    const focused = document.activeElement?.closest('#fp-board details')?.id;
    paint(board, html`<div class="flow-board">${groups.map(({ c, items }) => {
      const head = html`<h3 id="fp-${c.key}">${c.title}</h3><span class="flow-count" aria-label="${items.length} ${items.length === 1 ? 'paciente' : 'pacientes'}">${items.length}</span>`;
      const body = html`<div class="flow-patients">${items.length ? items.map((a) => flowCard(a, c.key, mem.date, readOnly)) : html`<p class="flow-empty">${q ? 'Sin coincidencias en este estado' : c.empty}</p>`}</div>`;
      if (mobile.matches && !items.length) {
        const id = 'fp-empty-' + c.key;
        return html`<details class="flow-col flow-${c.key}" id="${id}" ${opened.has(id) ? raw('open') : ''}><summary class="flow-col-head">${head}</summary>${body}</details>`;
      }
      return html`<section class="flow-col flow-${c.key}" aria-labelledby="fp-${c.key}"><header class="flow-col-head">${head}</header>${body}</section>`;
    })}</div>`);
    if (focused) document.getElementById(focused)?.querySelector('summary')?.focus({ preventScroll: true });
  };
  mobile.addEventListener('change', onLayoutChange);
  const schedule = () => { clearTimeout(timer); if (!stopped && document.body.contains(box)) timer = setTimeout(draw, REFRESH_MS); };
  async function draw() {
    if (stopped || !document.body.contains(box)) { stop(); return; }
    clearTimeout(timer); const sequence = ++request; const org = mem.org; const selectedDate = mem.date;
    $('#fp-updated', box).textContent = 'Actualizando…';
    try {
      const result = await flowBoard(org, selectedDate);
      if (stopped || sequence !== request || !document.body.contains(box)) return;
      rows = unified ? (result || []).filter(a => scopedProviders().some(p => p.id === a.provider_id)) : result || []; paint($('#fp-error', box), html``); paintRows();
      $('#fp-updated', box).textContent = `Actualizado a las ${new Date().toLocaleTimeString('es-DO', { timeZone: 'America/Santo_Domingo', hour: '2-digit', minute: '2-digit' })}`;
    } catch (err) {
      if (stopped || sequence !== request || !document.body.contains(box)) return;
      paint($('#fp-error', box), html`<div class="note bad">${friendlyError(err)} Usa «Actualizar» para volver a intentar.</div>`);
      $('#fp-updated', box).textContent = 'No se pudo actualizar';
    } finally { if (!stopped && sequence === request) schedule(); }
  }
  const changeContext = () => { displayFilters(); rows = []; paintRows(); paint($('#fp-error', box), html``); draw(); };
  $('#fp-org', box).addEventListener('change', (e) => { mem.org = e.target.value; shared.selectedOrg = mem.org; shared.center = ''; syncProvider(); changeContext(); });
  $('#fp-date', box).addEventListener('change', (e) => { mem.date = e.target.value || todayISO(); e.target.value = mem.date; shared.date = mem.date; changeContext(); });
  $('#fp-provider', box)?.addEventListener('change', e => {
    shared.provider = e.target.value; shared.center = ''; displayFilters(); paintRows();
  });
  $('#fp-search', box).addEventListener('input', paintRows);
  $('#fp-refresh', box).addEventListener('click', (e) => busy(e.currentTarget, draw));
  $('#fp-board', box).addEventListener('click', async (e) => {
    if (readOnly) return;
    const button = e.target.closest('button'); if (!button || button.disabled) return;
    if (button.dataset.call) {
      const id = button.dataset.call;
      const result = await formDialog({ title: 'Llamar a consulta', submitLabel: 'Llamar',
        body: html`<div class="field"><label for="fp-room">Sala o consultorio *</label><input id="fp-room" name="room" required maxlength="40" placeholder="Ej.: Sala 2"></div>`,
        onSubmit: async (d) => { if (!d.room?.trim()) return false; await callAppointmentIn(id, d.room.trim()); return true; }
      });
      if (result === true && !stopped) { toast('Paciente llamado a consulta', 'ok'); await draw(); }
      return;
    }
    const id = button.dataset.arrive || button.dataset.back; if (!id) return;
    await busy(button, async () => {
      try { await setAppointmentStatus(id, 'en_espera'); if (!stopped) { toast(button.dataset.arrive ? 'Paciente registrado en espera' : 'Paciente devuelto a espera', 'ok'); await draw(); } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
  });
  await draw();
}

function flowCard(a, col, selectedDate, readOnly) {
  const time = typeof a.time === 'string' && /^\d{2}:\d{2}/.test(a.time) ? a.time.slice(0, 5) : a.time;
  const wait = elapsed(col === 'esperando' ? a.status_changed_at : col === 'consulta' ? a.consult_started_at : null, selectedDate);
  return html`<article class="flow-card"><div class="flow-card-meta"><span class="flow-time">${time || 'Sin hora'}</span>${wait ? html`<span class="flow-wait">${col === 'esperando' ? 'Espera' : 'En consulta'} · ${wait}</span>` : ''}</div>
    <h4 class="flow-patient">${a.patient}</h4><div class="flow-doctor">${a.doctor}</div>${a.type ? html`<p class="flow-service">${a.type}</p>` : ''}${col === 'consulta' && a.room ? html`<p class="flow-room">Sala: ${a.room}</p>` : ''}${col === 'facturada' ? html`<span class="pill ok">Cobro registrado</span>` : ''}
    ${!readOnly && ['agendados', 'confirmados'].includes(col) ? html`<button class="btn" data-arrive="${a.id}">Registrar llegada</button>` : ''}
    ${!readOnly && col === 'esperando' ? html`<button class="btn primary" data-call="${a.id}">Llamar a consulta</button>` : ''}
    ${!readOnly && col === 'consulta' ? html`<button class="btn" data-back="${a.id}" title="La atención se cierra al registrar la reclamación o el cobro en Agenda">Volver a espera</button>` : ''}
  </article>`;
}
export default render;
