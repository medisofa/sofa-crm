import { documentDigits, isForeignDocument, documentHint, foreignUnavailable } from '../utils/patient-document.js';
/**
 * SOFA · Captura rápida de reclamaciones (Iteración 12, §8, §9, §10 y §18).
 * Flujo: Médico → ARS → fecha → paciente / NSS / autorización → servicio contratado
 *        → SIMON + CUPS + tarifa automáticos → Guardar y registrar siguiente.
 * La secretaria nunca escribe códigos ni tarifas cuando existe contrato vigente.
 * Todas las reglas se vuelven a verificar en PostgreSQL (public.capture_claim).
 */
import { html, render as paint, $ } from '../utils/dom.js';
import { toast, friendlyError, opt, busy, confirmDialog, fieldError, emptyView, formDialog } from '../utils/ui.js';
import { money, date, todayISO, dateTime } from '../utils/formatters.js';
import { claimStatus, CARE_MODES, DISCREPANCY_STATUS } from '../utils/constants.js';
import { can, isStaff } from '../utils/permissions.js';
import {
  captureProviders, activeArs, contractedServices, searchCatalog, patientLookup, myRecentClaims
} from '../services/claims.js';
import { requiredDocsPreview, dossierStatus } from '../services/dossier.js';
import { dossierPill } from './dossier-card.js';
import { captureIdentifiers } from './capture-identifiers.js';
import { viewAsState } from '../utils/view-as-state.js';
import { initCamara } from './captura-camara.js';
import { revisarCaptura, capturarConDiagnostico, mostrarAviso, limpiarAvisos, pistaCedula, cie10Suggestions } from '../services/calidad-dato.js';   // I61: calidad del dato
import { launchARSPortal } from '../services/ars-bridge.js';   // #146: acceso al portal PSS
import { scopeAgendaMemory } from '../utils/agenda-context.js';

/**
 * Selecciones conservadas entre visitas DENTRO DE LA MISMA IDENTIDAD: médico, ARS,
 * fecha, clínica, modalidad y cuenta de la sesión. `scopeAgendaMemory` reinicia el
 * objeto al cambiar la terna (user_id, organization_id, role, viewAs.sessionId),
 * evitando que un admin que entró en modo «Ver como» organización A arrastre
 * `clinic` (texto libre no filtrado por RLS) o `sessionCount` al volver a su
 * identidad real, como ya cerró Etapa 01 para los módulos de agenda.
 */
const memory = { provider: '', ars: '', date: '', clinic: '', careMode: 'ambulatorio', sessionCount: 0 };
const MEMORY_DEFAULTS = { provider: '', ars: '', date: '', clinic: '', careMode: 'ambulatorio', sessionCount: 0 };
const pct = (a, b) => (b ? Math.round((10000 * (a - b)) / b) / 100 : 0);

export async function render(main, ctx) {
  scopeAgendaMemory(memory, ctx, MEMORY_DEFAULTS);
  const role = ctx.role;
  const staff = isStaff(role);
  const S = { providers: [], ars: [], services: [], service: null, catalogPick: null, saving: false };

  paint(main, html`
    <div class="page-head capture-head"><div class="t"><h2>Captura rápida</h2>
      <p>Registra cada servicio como una reclamación individual. Los códigos SIMON/CUPS y la tarifa salen del contrato del médico con la ARS.</p></div>
      <div class="toolbar no-print" style="margin:0">${memory.sessionCount ? html`<span class="pill info" id="sessCnt">${memory.sessionCount} registrada${memory.sessionCount > 1 ? 's' : ''} esta sesión</span>` : ''}<a class="btn" href="#/reclamaciones">Ver reclamaciones</a></div></div>
    <details class="capture-guide"><summary>Cómo se procesa la reclamación</summary>
      <p>Registre un servicio por reclamación. Los códigos SIMON/CUPS y la tarifa se toman del contrato. Tras guardar, la reclamación pasa a validación antes de enviarse a la ARS.</p>
    </details>
    <ul class="stepper" aria-label="Flujo de reclamación">
      <li class="now">1 · Captura</li>
      <li>2 · Validación</li>
      <li>3 · En ARS</li>
      <li>4 · Cobrada</li>
    </ul>
    <div class="note info" style="margin-bottom:16px">Estás en el <b>primer paso</b>. Una vez guardada, la reclamación entra a validación para ser radicada a la ARS.</div>
    <div class="grid two" style="align-items:start">
      <form class="card" id="cf" novalidate autocomplete="off" aria-describedby="kbhelp">
        <h2>Nueva reclamación</h2>
        <div class="form-grid">
          <button type="button" class="capture-toggle" aria-expanded="true" aria-controls="c_coverage"><span>1</span><b>Médico y cobertura<small id="c_coverage_summary"></small></b></button>
          <div class="capture-group" id="c_coverage">
          <div class="field"><label for="c_prov"><span class="capture-wide">1 · </span>Médico *</label><select id="c_prov" name="provider" required><option value="">Cargando…</option></select></div>
          <div class="field"><label for="c_ars"><span class="capture-wide">2 · </span>ARS *</label><select id="c_ars" name="ars" required><option value="">Cargando…</option></select></div>
          <div class="field"><label for="c_date"><span class="capture-wide">3 · </span>Fecha del servicio *</label><input id="c_date" name="service_date" type="date" required max="${todayISO()}"></div>
          <div class="field"><label for="c_mode">Modalidad</label><select id="c_mode" name="care_mode">${CARE_MODES.map(([v, l]) => opt(v, l, memory.careMode))}</select></div>
          </div>
          <button type="button" class="capture-toggle" aria-expanded="true" aria-controls="c_patient"><span>2</span><b>Paciente y autorización<small id="c_patient_summary"></small></b></button>
          <div class="capture-group" id="c_patient">
          <div class="field" style="grid-column:1/-1"><label for="c_pat"><span class="capture-wide">4 · </span>Paciente *</label><input id="c_pat" name="patient_name" list="c_pats" required maxlength="150" placeholder="Nombre completo (escriba 2 letras o el NSS para buscar)"><datalist id="c_pats"></datalist></div>
          <div class="field"><label for="c_nss">NSS / No. afiliado *</label><input id="c_nss" name="member" required maxlength="40" inputmode="numeric"></div>
          <div id="arsPortalBridge" style="grid-column:1/-1" aria-live="polite"></div>
          <div class="field"><label for="c_auth">No. de autorización <span id="authReq">*</span></label><input id="c_auth" name="authorization" maxlength="60"></div>
          <div class="field"><label for="c_authdate">Fecha de la autorización</label><input id="c_authdate" name="authdate" type="date" max="${todayISO()}"><span class="hint">Avisa a los 150 días si no se ha radicado</span></div>
          <div class="field"><label for="c_doc">Cédula del paciente o documento extranjero</label><input id="c_doc" name="patient_doc" maxlength="20" inputmode="numeric" autocomplete="off" placeholder="000-0000000-0">
            <span class="hint">${documentHint}</span><button type="button" id="reviewDoc" class="btn sm" hidden>Revisar los 11 dígitos</button></div><div id="globalPatientMatch" style="grid-column:1/-1"></div>
          <div class="field"><label for="c_dx">Diagnóstico (CIE-10)</label><input id="c_dx" name="diagnosis" maxlength="60" autocomplete="off" placeholder="Ej.: I10, E11.9"><span class="hint">SOFA sugiere códigos según servicio, SIMON y CUPS. Confirma el diagnóstico documentado; puedes escribir otro código.</span><div id="dxSuggest" class="small" style="margin-top:6px"></div></div>
          <div class="field"><label for="c_clinic">Centro / clínica</label><input id="c_clinic" name="clinic" maxlength="120"></div>
          </div>
          <strong class="capture-mobile capture-step"><span>3</span>Servicio e importe</strong>
          <div class="field" style="grid-column:1/-1"><label for="c_srv"><span class="capture-wide">5 · </span>Servicio contratado *</label>
            <select id="c_srv" name="procedure" required disabled><option value="">Seleccione médico, ARS y fecha</option></select>
            <span class="hint" id="srvHint">Solo aparecen los servicios contratados para ese médico con esa ARS en la fecha del servicio.</span></div>
        </div>
        <div id="capture-identifiers" aria-live="polite"></div>
        <div id="srvInfo" aria-live="polite"></div>
        <div id="notContracted"></div>
        <div class="form-grid">
          <div class="field"><label for="c_qty">Cantidad</label><div class="capture-qty"><button type="button" class="btn" id="c_minus" aria-label="Restar una unidad">−</button><input id="c_qty" name="quantity" type="number" min="1" step="1" value="1" inputmode="numeric"><button type="button" class="btn" id="c_plus" aria-label="Sumar una unidad">+</button></div></div>
          <div class="field"><label for="c_amt">Monto unitario a reclamar</label><input id="c_amt" name="amount" type="number" min="0" step="0.01" inputmode="decimal" placeholder="Tarifa automática"></div>
        </div>
        <div class="capture-total"><label for="c_total">Total a reclamar</label><output id="c_total" for="c_qty c_amt" aria-live="polite">—</output></div>
        <div id="diffBox" aria-live="assertive"></div>
        <div class="field"><label for="c_notes">Observaciones</label><input id="c_notes" name="notes" maxlength="300"></div>
        <label class="check" style="margin:8px 0"><input type="checkbox" id="c_keep"> Mantener el mismo paciente para el siguiente registro (varios servicios del mismo paciente)</label>
        <div id="dupBox"></div>
        <div id="camHost"></div>
        <div class="toolbar" style="margin-top:10px">
          <button class="btn primary" type="submit" id="save"><span class="capture-wide">Guardar y registrar siguiente</span><span class="capture-mobile">Revisar reclamación</span></button>
          <button class="btn" type="button" id="clear">Limpiar</button>
        </div>
        <p class="small muted" id="kbhelp">Teclado: <b>Tab</b> avanza entre campos · <b>Ctrl + Enter</b> <span class="capture-wide">guarda desde cualquier campo</span><span class="capture-shortcut">abre la revisión</span> · <b>Esc</b> limpia el paciente.</p>
      </form>
      <div class="card"><h2>Registradas recientemente</h2><div id="recent"></div></div>
    </div>`);

  const form = $('#cf', main);
  if (viewAsState.active) {
    const aviso = document.createElement('p'); aviso.className = 'note info'; aviso.textContent = 'Modo soporte, solo lectura. Salga del modo soporte para registrar reclamaciones o actualizar códigos.'; form.prepend(aviso);
    $('#save', main).disabled = true;
  }
  const refreshIdentifiers = captureIdentifiers($('#capture-identifiers', main));
  const el = (id) => $(`#${id}`, main);
  /** Las tareas asíncronas (búsquedas, cargas) terminan después de que el usuario puede haber salido de la pantalla */
  const alive = () => document.body.contains(form);
  el('c_date').value = memory.date || todayISO();
  el('c_clinic').value = memory.clinic || '';
  // 4.5.2: fotografiar documentos (autorización, receta, carnet, cédula, factura); las fotos suben al guardar la reclamación
  const cam = initCamara({ host: el('camHost'), el, ars: () => S.ars, services: () => S.services });

  // ------------------------------------------------------------ catálogos
  try {
    [S.providers, S.ars] = await Promise.all([captureProviders(), activeArs()]);
  } catch (err) { paint(el('recent'), html`<div class="note bad">${friendlyError(err)}</div>`); }
  if (!S.providers.length) {
    paint(form, emptyView('Sin médicos asignados', role === 'capturer'
      ? 'Tu usuario todavía no tiene médicos asignados. Pide al administrador de SOFA que te asigne los médicos para los que registras reclamaciones.'
      : 'No hay médicos activos visibles para tu usuario.'));
    return;
  }
  // 1.6: abierta desde la agenda (#/captura/cita-<id>): se prellena con la cita y al guardar la marca como atendida
  let cita = null;
  if (String(ctx.arg || '').startsWith('cita-')) {
    try {
      const { getAppointmentForCapture } = await import('../services/consultorio.js');
      cita = await getAppointmentForCapture(ctx.arg.slice(5));
      if (cita) { memory.provider = cita.provider_id; memory.ars = cita.ars_id || memory.ars; memory.date = cita.appointment_date; }
    } catch (err) { toast(friendlyError(err), 'bad'); }
  }
  if (!S.providers.some((p) => p.id === memory.provider)) memory.provider = S.providers.length === 1 ? S.providers[0].id : '';
  if (!S.ars.some((a) => a.id === memory.ars)) memory.ars = S.ars.length === 1 ? S.ars[0].id : '';
  paint(el('c_prov'), html`<option value="">Seleccione…</option>${S.providers.map((p) => opt(p.id, staff && p.organizations?.legal_name && p.organizations.legal_name !== p.full_name ? `${p.full_name} · ${p.organizations.legal_name}` : p.full_name, memory.provider))}`);
  paint(el('c_ars'), html`<option value="">Seleccione…</option>${S.ars.map((a) => opt(a.id, a.name, memory.ars))}`);

  const mobile = window.matchMedia('(max-width: 599px)');
  const selected = id => el(id).selectedOptions[0]?.textContent || '';
  const mask = value => !value ? '—' : value.length > 4 ? '•••• ' + value.slice(-4) : '••••';
  function summaries() {
    el('c_coverage_summary').textContent = [selected('c_prov'), selected('c_ars'), date(el('c_date').value), selected('c_mode')].join(' · ');
    el('c_patient_summary').textContent = [el('c_pat').value.trim() || 'Sin paciente', 'NSS ' + mask(el('c_nss').value), 'Aut. ' + mask(el('c_auth').value)].join(' · ');
  }
  for (const toggle of form.querySelectorAll('.capture-toggle')) {
    toggle.addEventListener('click', () => {
      summaries();
      toggle.setAttribute('aria-expanded', String(toggle.getAttribute('aria-expanded') !== 'true'));
    });
  }
  function focusField(input) {
    input.closest('.capture-group')?.previousElementSibling.setAttribute('aria-expanded', 'true');
    input.focus();
  }
  function updateTotal() {
    const quantity = Number(el('c_qty').value || 1);
    const entered = el('c_amt').value;
    const rate = S.service?.amount;
    const unit = entered === '' || (rate != null && Math.abs(Number(entered) - Number(rate)) < 0.005)
      ? rate : Number(entered);
    const total = quantity * Number(unit);
    const valid = (S.service || S.catalogPick) && unit != null && Number.isFinite(total) && quantity > 0 && unit >= 0;
    el('c_total').value = valid ? money(total) : '—';
    el('c_minus').disabled = quantity <= 1;
  }
  for (const [id, delta] of [['c_plus', 1], ['c_minus', -1]]) {
    el(id).addEventListener('click', () => {
      const input = el('c_qty');
      input.value = String(Math.max(1, Number(input.value || 1) + delta));
      input.dispatchEvent(new Event('input', { bubbles: true }));
    });
  }
  el('c_qty').addEventListener('input', updateTotal);
  form.addEventListener('change', summaries);

  // ------------------------------------------------------------ portal PSS bridge
  function updatePortalBridge() {
    const selectedArs = S.ars.find((a) => a.id === el('c_ars').value);
    const bridge = el('arsPortalBridge');
    if (!bridge) return;
    if (!selectedArs?.portal_url) {
      paint(bridge, html`<div class="hint" style="margin-top:-8px;font-size:12px;color:var(--ink-2)">Verifica la elegibilidad del paciente en el portal web de su ARS o en SISALRIL antes de radicar — la cobertura no se valida automáticamente en este paso.</div>`);
      return;
    }
    paint(bridge, html`<div class="note info" style="margin-top:-8px;padding:8px 12px;display:flex;align-items:center;gap:10px;flex-wrap:wrap">
      <span style="flex:1;min-width:0;font-size:13px">Verifica elegibilidad en el portal de <b>${selectedArs.name}</b> — los datos del paciente se copian al portapapeles.</span>
      <button type="button" class="btn" id="arsPortalBtn" style="white-space:nowrap;flex-shrink:0">🔗 Ir al portal ARS</button>
    </div>`);
    el('arsPortalBtn')?.addEventListener('click', () => {
      launchARSPortal(selectedArs, {
        member:        el('c_nss')?.value,
        patientDoc:    el('c_doc')?.value,
        patientName:   el('c_pat')?.value,
        serviceDate:   el('c_date')?.value,
        diagnosis:     el('c_dx')?.value,
        procedureName: S.service?.name,
        simon:         S.service?.simon,
        cups:          S.service?.cups,
      });
    });
  }
  updatePortalBridge();

  /** Al cambiar la ARS desde el código (paciente reutilizado): recarga servicios y el botón del portal */
  const onArs = async () => { summaries(); await loadServices(); updatePortalBridge(); };

  // ------------------------------------------------------------ servicios contratados
  let srvSeq = 0;
  async function loadServices() {
    const provider = el('c_prov').value; const ars = el('c_ars').value; const d = el('c_date').value;
    memory.provider = provider; memory.ars = ars; memory.date = d;
    refreshIdentifiers(provider, ars, null);
    S.service = null; S.catalogPick = null; paint(el('srvInfo'), html``); paint(el('notContracted'), html``); drawDiff();
    const sel = el('c_srv');
    if (!provider || !ars || !d) { sel.disabled = true; paint(sel, html`<option value="">Seleccione médico, ARS y fecha</option>`); return; }
    const my = ++srvSeq;
    sel.disabled = true; paint(sel, html`<option value="">Cargando servicios contratados…</option>`);
    try {
      const rows = await contractedServices(provider, ars, d);
      if (my !== srvSeq || !alive()) return;
      S.services = rows;
      sel.disabled = false;
      paint(sel, html`<option value="">${rows.length ? `Seleccione (${rows.length} contratados)…` : 'Tarifario pendiente: seleccione un servicio del catálogo'}</option>
        ${rows.map((r) => opt(r.procedure_id, `${r.name}${r.cups ? ` · CUPS ${r.cups}` : ''}${r.simon ? ` · SIMON ${r.simon}` : ''} · ${money(r.amount)}`))}
        <option value="__catalog">${rows.length ? '¿No aparece? Buscar en el catálogo maestro…' : 'Capturar con tarifario pendiente'}</option>`);
      if (rows.length === 1) { sel.value = rows[0].procedure_id; pickService(); }
    } catch (err) { if (my === srvSeq && alive()) { paint(sel, html`<option value="">Error al cargar</option>`); toast(friendlyError(err), 'bad'); } }
  }

  function pickService() {
    const v = el('c_srv').value;
    S.catalogPick = null; paint(el('notContracted'), html``);
    if (v === '__catalog') { refreshIdentifiers(el('c_prov').value, el('c_ars').value, null); S.service = null; paint(el('srvInfo'), html``); openCatalog(); drawDiff(); return; }
    S.service = S.services.find((s) => s.procedure_id === v) || null;
    const s = S.service;
    refreshIdentifiers(el('c_prov').value, el('c_ars').value, s);
    el('c_amt').value = s ? Number(s.amount).toFixed(2) : '';
    paint(el('srvInfo'), s ? html`<div class="note ok" style="margin:6px 0 10px">
      <b>${s.name}</b><br>
      SIMON <b class="mono">${s.simon || '—'}</b> · CUPS <b class="mono">${s.cups || '—'}</b>${s.internal_code ? html` · Interno <span class="mono">${s.internal_code}</span>` : ''}${s.ars_service_code ? html` · Código ARS <span class="mono">${s.ars_service_code}</span>` : ''}<br>
      Tarifa contractual <b>${money(s.amount)}</b> · vigente ${date(s.valid_from)}${s.valid_to ? ` al ${date(s.valid_to)}` : ' en adelante'}${s.contract_ref ? html` · contrato <span class="mono">${s.contract_ref}</span>` : ''}
      <div class="small" style="margin-top:4px" id="reqDocs"></div></div>` : html``);
    if (s) { loadReqDocs(); loadDxSuggestions(); } else paint(el('dxSuggest'), html``);
    drawDiff();
  }

  /** Servicio existente en el catálogo pero NO contratado (§10) */
  async function openCatalog() {
    const pick = await formDialog({
      title: 'Buscar en el catálogo maestro', submitLabel: 'Usar este servicio', wide: true,
      body: html`<div class="field"><label for="cat_q">Nombre, código interno, SIMON, CUPS o especialidad</label><input id="cat_q" class="input" type="search" autocomplete="off"></div>
        <div id="cat_r" class="list" style="max-height:320px;overflow:auto"></div><input type="hidden" name="id" id="cat_id">`,
      onOpen: (f) => {
        let t; const q = f.querySelector('#cat_q'); const box = f.querySelector('#cat_r');
        const run = async () => {
          try {
            const rows = await searchCatalog(q.value, 20);
            paint(box, rows.length ? html`${rows.map((r) => html`<label class="li" style="cursor:pointer"><input type="radio" name="pick" value="${r.id}" data-name="${r.name}">
              <div class="b"><div class="t1">${r.name}</div><div class="t2">${[r.internal_code, r.simon && `SIMON ${r.simon}`, r.cups && `CUPS ${r.cups}`, r.specialty || r.category].filter(Boolean).join(' · ')}</div></div></label>`)}`
              : html`<p class="small muted">Sin coincidencias.</p>`);
          } catch (err) { paint(box, html`<div class="note bad">${friendlyError(err)}</div>`); }
        };
        q.addEventListener('input', () => { clearTimeout(t); t = setTimeout(run, 300); }); run();
      },
      onSubmit: async (d, f) => {
        const r = f.querySelector('input[name=pick]:checked');
        if (!r) { toast('Seleccione un servicio', 'bad'); return false; }
        return { id: r.value, name: r.dataset.name };
      }
    });
    if (!pick) { el('c_srv').value = ''; return; }
    const contracted = S.services.find((s) => s.procedure_id === pick.id);
    if (contracted) { el('c_srv').value = pick.id; pickService(); return; }
    S.catalogPick = pick; el('c_amt').value = '';
    const admin = can('claims.exception', role);
    const pending = S.services.length === 0 ? 'pendiente' : 'bloquear';
    paint(el('notContracted'), html`<div class="note bad" role="alert" style="margin:6px 0 10px">
      <b>${pick.name}</b><br>Este servicio existe en el catálogo, pero no está registrado como contratado/autorizado para este médico con esta ARS.
      <div class="field" style="margin-top:8px"><label for="nc_mode">¿Qué desea hacer?</label>
        <select id="nc_mode" name="nc_mode">
          ${opt('bloquear', 'No registrar (corregir el servicio)', pending)}
          ${opt('pendiente', 'Registrar como “Pendiente de configuración” y solicitar revisión del contrato', pending)}
          ${admin ? opt('excepcion', 'Excepción administrativa auditada (solo administradores)') : ''}
        </select></div>
      <div class="field" id="nc_rs" hidden><label for="nc_reason">Motivo de la excepción (mín. 10 caracteres, queda en bitácora) *</label><textarea id="nc_reason" name="nc_reason" rows="2" class="input"></textarea></div>
      <p class="small">Indique el monto a reclamar: sin contrato no hay tarifa automática. La reclamación no será válida para radicar hasta configurar el contrato o autorizar la excepción.</p></div>`);
    el('nc_mode').addEventListener('change', (e) => { el('nc_rs').hidden = e.target.value !== 'excepcion'; });
    el('c_amt').focus();
  }

  // ------------------------------------------------------------ CIE-10 sugerido
  let dxSeq = 0;
  async function loadDxSuggestions(query = '') {
    const box = el('dxSuggest'); if (!box) return;
    const procedure = S.service?.procedure_id || S.catalogPick?.id || null;
    if (!procedure && !query) { paint(box, html``); return; }
    const my = ++dxSeq;
    try {
      const rows = await cie10Suggestions(procedure, query || null, 10);
      if (my !== dxSeq || !alive()) return;
      if (!rows.length) {
        paint(box, query ? html`Sin coincidencias en el catálogo CIE-10 de referencia.` : html`Sin sugerencia automática. Escribe el CIE-10 documentado.`);
        return;
      }
      paint(box, html`<div class="note info" style="margin:0">
        <b>${query ? 'Resultados CIE-10' : 'CIE-10 sugeridos'}</b>
        <div class="small muted">Sugerencia administrativa; no sustituye el diagnóstico documentado por el profesional.</div>
        <div class="toolbar" style="margin-top:6px;gap:6px;flex-wrap:wrap">
          ${rows.map((r) => html`<button type="button" class="btn sm" data-dx="${r.code}" title="${r.rationale || ''}">${r.code} · ${r.title_es}${r.confidence && r.confidence !== 'manual' ? ` · ${r.confidence}` : ''}</button>`)}
        </div>
        ${!query ? html`<div class="small muted" style="margin-top:6px">Basado en: ${[rows[0]?.matched_by, rows[0]?.simon && `SIMON ${rows[0].simon}`, rows[0]?.cups && `CUPS ${rows[0].cups}`].filter(Boolean).join(' · ') || 'tipo de servicio'}.</div>` : ''}
      </div>`);
      box.querySelectorAll('[data-dx]').forEach((b) => b.addEventListener('click', () => {
        el('c_dx').value = b.dataset.dx;
        revisarDato();
        toast(`CIE-10 ${b.dataset.dx} seleccionado. Confirma que coincide con el diagnóstico documentado.`);
      }));
    } catch (_) { paint(box, html`<span class="muted">No se pudieron cargar sugerencias CIE-10; puedes escribir el código manualmente.</span>`); }
  }

  let dxTimer;
  el('c_dx').addEventListener('input', () => {
    clearTimeout(dxTimer);
    const q = el('c_dx').value.trim();
    dxTimer = setTimeout(() => {
      if (q.length >= 2) loadDxSuggestions(q); else if (S.service || S.catalogPick) loadDxSuggestions();
    }, 300);
  });

  /** Documentos del expediente según servicio + ARS + modalidad (Iteración 13) */
  let reqSeq = 0;
  async function loadReqDocs() {
    const box = el('reqDocs'); if (!box || !S.service) return;
    const my = ++reqSeq;
    try {
      const rows = await requiredDocsPreview(S.service.procedure_id, el('c_ars').value, el('c_mode').value);
      if (my !== reqSeq || !alive()) return;
      const must = rows.filter((r) => r.requirement === 'obligatorio').map((r) => r.name);
      paint(box, must.length ? html`Expediente (${el('c_mode').selectedOptions[0]?.textContent || ''}): <b>${must.join(', ')}</b>. Adjúntelos desde la reclamación.` : html`Sin documentos obligatorios.`);
    } catch { /* informativo */ }
  }

  // ------------------------------------------------------------ alerta de diferencia tarifaria (§9)
  function drawDiff() {
    updateTotal();
    const s = S.service; const box = el('diffBox');
    const v = el('c_amt').value === '' ? null : Number(el('c_amt').value);
    if (!s || v == null || Math.abs(v - Number(s.amount)) < 0.005) { if (box.dataset.shown) { paint(box, html``); delete box.dataset.shown; } return; }
    const d = v - Number(s.amount);
    const keep = box.querySelector('#d_reason')?.value || '';
    box.dataset.shown = '1';
    paint(box, html`<div class="note bad" role="alert" style="margin:0 0 10px">
      <b>ALERTA DE DIFERENCIA TARIFARIA</b>
      <dl class="kv" style="margin:6px 0"><dt>Tarifa contractual</dt><dd>${money(s.amount)}</dd><dt>Monto introducido</dt><dd>${money(v)}</dd>
        <dt>Diferencia</dt><dd><b>${money(d)}</b> (${pct(v, Number(s.amount))} %)</dd></dl>
      ${can('claims.discrepancy', role)
        ? html`<p class="small">Tu rol puede autorizar la diferencia: quedará registrada en bitácora como autorizada con tu usuario.</p>`
        : html`<p class="small">Se registrará como <b>diferencia pendiente</b>: un supervisor de facturación debe autorizarla antes de radicar.</p>`}
      <div class="field"><label for="d_reason">Motivo de la diferencia (obligatorio) *</label><input id="d_reason" name="discrepancy_reason" maxlength="300" value="${keep}"></div>
      <button type="button" class="btn" id="d_reset">Usar la tarifa contractual</button></div>`);
    el('d_reset').addEventListener('click', () => { el('c_amt').value = Number(s.amount).toFixed(2); drawDiff(); el('c_notes').focus(); });
  }

  // ------------------------------------------------------------ pacientes ya registrados
  let pt; let patients = [];
  const lookup = (q) => { clearTimeout(pt); pt = setTimeout(async () => {
    if (!alive()) return;
    const provider = el('c_prov').value; if (!provider) return;
    try {
      patients = await patientLookup(provider, q);
      if (!alive()) return;
      paint(el('c_pats'), html`${patients.map((p) => html`<option value="${p.patient_name}">${p.member_number || ''}${p.last_service ? ` · último ${date(p.last_service)}` : ''}</option>`)}`);
    } catch { /* autocompletar es opcional */ }
  }, 250); };
  el('c_pat').addEventListener('input', (e) => {
    lookup(e.target.value);
    const hit = patients.find((p) => p.patient_name === e.target.value);
    if (hit) { if (!el('c_nss').value) el('c_nss').value = hit.member_number || ''; if (!el('c_doc').value) { el('c_doc').value = hit.patient_doc || ''; localDocHint(); } }
  });
  el('c_nss').addEventListener('change', (e) => {
    if (el('c_pat').value || String(e.target.value).trim().length < 3) return;
    const member = e.target.value, provider = el('c_prov').value, doc = el('c_doc').value;
    patientLookup(provider, member).then((rows) => {
      if (!alive() || e.target.value !== member || el('c_prov').value !== provider || el('c_doc').value !== doc) return;
      const hit = rows.find((p) => p.member_number === e.target.value.trim());
      if (hit && !el('c_pat').value) { el('c_pat').value = hit.patient_name; if (!el('c_doc').value) { el('c_doc').value = hit.patient_doc || ''; localDocHint(); } summaries(); toast(`Paciente encontrado: ${hit.patient_name}`); }
    }).catch(() => {});
  });

  const syncAuth = () => { el('authReq').textContent = el('c_mode').value === 'emergencia' ? '(opcional en emergencia)' : '*'; };
  el('c_prov').addEventListener('change', loadServices);
  el('c_ars').addEventListener('change', loadServices);
  el('c_ars').addEventListener('change', updatePortalBridge);
  el('c_date').addEventListener('change', loadServices);
  el('c_mode').addEventListener('change', () => { memory.careMode = el('c_mode').value; syncAuth(); loadReqDocs(); });
  el('c_srv').addEventListener('change', pickService);
  el('c_amt').addEventListener('input', drawDiff);
  syncAuth();

  // ------------------------------------------------------------ I61 · calidad del dato (avisos en la misma casilla)
  const dqCampos = { cedula: 'c_doc', nss: 'c_nss', diagnostico: 'c_dx' };
  let dqSeq = 0;
  const docInput = el('c_doc');
  const reviewDoc = el('reviewDoc');
  const checkMessage = 'El dígito verificador no coincide. Compara los 11 números con el documento, incluido el cero inicial si lo tiene. El error puede estar en cualquier posición.';
  function docHint(message, level) {
    mostrarAviso(docInput, message, level);
    reviewDoc.hidden = !message;
    reviewDoc.textContent = documentDigits(docInput.value).length === 11 ? 'Revisar los 11 dígitos' : 'Revisar documento';
    if (message) docInput.setAttribute('aria-describedby', 'c_doc-dq');
    else docInput.removeAttribute('aria-describedby');
  }
  function documentIssue(value) {
    if (isForeignDocument(value)) return null;
    if (value.trim() && !/^\d{11}$/.test(documentDigits(value))) return { nivel: 'bloquea', mensaje: documentHint };
    return pistaCedula(value);
  }
  function localDocHint() {
    const hint = documentIssue(docInput.value);
    docHint(hint?.nivel === 'advierte' ? checkMessage : hint?.mensaje, hint?.nivel);
  }
  reviewDoc.addEventListener('click', () => { docInput.focus(); docInput.select(); });
  docInput.addEventListener('input', () => {
    dqSeq++;
    if (docInput.value.replace(/[\s-]/g, '').length >= 11) localDocHint();
    else docHint();
  });
  const issueText = issue => issue.codigo === 'cedula_digito' ? checkMessage : issue.mensaje;
  async function revisarDato() {
    const seq = ++dqSeq;
    const doc = el('c_doc').value.trim(); const nss = el('c_nss').value.trim(); const dx = el('c_dx').value.trim();
    limpiarAvisos(el('c_doc'), el('c_nss'), el('c_dx'));
    localDocHint();
    const org = S.providers.find((p) => p.id === el('c_prov').value)?.organization_id;
    if (!org || (!doc && !nss && !dx)) return;
    try {
      const r = await revisarCaptura({ org, ars: el('c_ars').value, procedure: S.service?.procedure_id || S.catalogPick?.id || '', diagnosis: dx, doc: isForeignDocument(doc) ? documentDigits(doc) : doc, member: nss });
      if (!alive() || seq !== dqSeq || doc !== docInput.value.trim() || nss !== el('c_nss').value.trim() || dx !== el('c_dx').value.trim()) return;
      limpiarAvisos(el('c_doc'), el('c_nss'), el('c_dx'));
      const vistos = {};
      (r.issues || []).forEach((i) => { const id = dqCampos[i.campo]; if (!id) return; vistos[id] = [...(vistos[id] || []), i]; });
      if (!vistos.c_doc) localDocHint();
      for (const [id, lista] of Object.entries(vistos)) {
        const message = lista.map(issueText).join(' ');
        const level = lista.some(i => i.efectivo === 'bloquear') ? 'bloquea' : 'advierte';
        if (id === 'c_doc' && isForeignDocument(doc) && level === 'bloquea') {
          docHint('El servidor rechazó el documento extranjero. Verifica los 14 dígitos sin recortarlos.', level);
        } else if (id === 'c_doc') docHint(message, level);
        else mostrarAviso(el(id), message, level);
      }
    } catch { /* la revisión en vivo es una ayuda: el servidor vuelve a revisar al guardar */ }
  }
  ['c_doc', 'c_nss', 'c_dx'].forEach((i) => el(i).addEventListener('change', revisarDato));
  el('c_srv').addEventListener('change', () => { if (el('c_dx').value.trim()) revisarDato(); });

  // ------------------------------------------------------------ Registro Universal de Pacientes
  let globalSeq = 0;
  function invalidatePatientMatch() {
    globalSeq++;
    el('globalPatientMatch').replaceChildren();
  }
  for (const id of ['c_doc', 'c_nss', 'c_pat']) el(id).addEventListener('input', invalidatePatientMatch);
  async function checkUniversalPatient() {
    invalidatePatientMatch();
    const box = el('globalPatientMatch'); if (!box) return;
    const cedula = el('c_doc').value.trim(), nss = el('c_nss').value.trim();
    if (documentIssue(cedula) || (!cedula && !nss)) { paint(box, html``); return; }
    const my = ++globalSeq;
    try {
      const r = await import('../services/iter18.js').then((m) => m.rpc('global_patient_lookup', {
        p_cedula: isForeignDocument(cedula) ? documentDigits(cedula) : cedula || null, p_nss: nss || null, p_name: el('c_pat').value.trim() || null, p_birth: null, p_phone: null
      }));
      if (my !== globalSeq || !alive() || cedula !== docInput.value.trim() || nss !== el('c_nss').value.trim()) return;
      if (r?.match === 'exact' && r.patient) {
        paint(box, html`<div class="note info"><b>Paciente encontrado</b> · ${r.patient.full_name}. SOFA puede reutilizar solo sus datos administrativos; no traerá consultas, diagnósticos ni notas anteriores.
          <div class="toolbar" style="margin-top:6px"><button type="button" class="btn sm" id="useGlobalPatient">Usar datos del paciente</button></div></div>`);
        el('useGlobalPatient')?.addEventListener('click', async () => {
          if (my !== globalSeq || !alive()) return;
          el('c_pat').value = r.patient.full_name || el('c_pat').value;
          el('c_doc').value = r.patient.cedula || el('c_doc').value;
          el('c_nss').value = r.patient.nss || r.patient.member_number || el('c_nss').value;
          summaries(); revisarDato();
          if (r.patient.ars_id && S.ars.some((a) => a.id === r.patient.ars_id)) { el('c_ars').value = r.patient.ars_id; await onArs(); }
          const orgId = S.providers.find((p) => p.id === el('c_prov').value)?.organization_id;
          if (orgId) {
            try { const { rpc } = await import('../services/iter18.js'); await rpc('attach_global_patient', { p_global: r.patient.id, p_org: orgId }); } catch (_) { console.warn('attach_global_patient falló', _); }
          }
          paint(box, html`<div class="note ok">Datos administrativos reutilizados. La nueva consulta continúa limpia.</div>`);
        });
      } else if (r?.match === 'conflict') {
        paint(box, html`<div class="note bad">La cédula y el NSS apuntan a registros diferentes. Revise los identificadores antes de continuar.</div>`);
      } else paint(box, html``);
    } catch (_) { if (my === globalSeq && alive()) paint(box, html``); }
  }
  el('c_doc').addEventListener('change', checkUniversalPatient);
  el('c_nss').addEventListener('change', checkUniversalPatient);

  // ------------------------------------------------------------ guardar
  const clearPatient = () => {
    dqSeq++; invalidatePatientMatch(); docHint();
    ['c_pat', 'c_nss', 'c_auth', 'c_authdate', 'c_doc', 'c_dx', 'c_notes'].forEach((i) => { el(i).value = ''; fieldError(el(i), ''); });
    limpiarAvisos(el('c_doc'), el('c_nss'), el('c_dx'));
    el('c_qty').value = '1'; updateTotal(); summaries(); paint(el('dupBox'), html``); cam.limpiar();
  };
  function values() {
    return {
      provider: el('c_prov').value, ars: el('c_ars').value, serviceDate: el('c_date').value,
      procedure: S.service?.procedure_id || S.catalogPick?.id || '',
      patientName: el('c_pat').value.trim(), member: el('c_nss').value.trim(), authorization: el('c_auth').value.trim(), patientDoc: el('c_doc').value.trim(), diagnosis: el('c_dx').value.trim(),
      quantity: Number(el('c_qty').value || 1), careMode: el('c_mode').value, clinic: el('c_clinic').value.trim(), notes: el('c_notes').value.trim()
    };
  }
  function validate(v) {
    let ok = true;
    const need = [['c_prov', v.provider, 'Seleccione el médico'], ['c_ars', v.ars, 'Seleccione la ARS'], ['c_date', v.serviceDate, 'Indique la fecha'],
      ['c_pat', v.patientName.length >= 3, 'Mínimo 3 caracteres'], ['c_nss', v.member.length >= 3, 'Indique el NSS'],
      ['c_auth', v.careMode === 'emergencia' || v.authorization.length >= 2, 'Indique la autorización (solo emergencias van sin ella)'],
      ['c_srv', v.procedure, 'Seleccione el servicio']];
    need.forEach(([id, good, msg]) => { fieldError(el(id), good ? '' : msg); if (!good && ok) { ok = false; focusField(el(id)); } });
    if (ok && v.serviceDate > todayISO()) { fieldError(el('c_date'), 'La fecha no puede ser futura'); focusField(el('c_date')); ok = false; }
    if (ok && !(v.quantity > 0)) { fieldError(el('c_qty'), 'Debe ser mayor que cero'); el('c_qty').focus(); ok = false; }
    return ok;
  }

  async function save(allowDuplicate = false) {
    if (viewAsState.active) { toast('Modo soporte, solo lectura. Salga del modo soporte para registrar una reclamación.', 'warn'); return; }
    const v = values();
    if (!validate(v)) return;
    const issue = documentIssue(v.patientDoc);
    if (issue?.nivel === 'bloquea' || docInput.dataset.dq === 'bloquea') {
      if (issue?.nivel === 'bloquea') localDocHint();
      focusField(docInput);
      return;
    }
    if (issue) {
      const checked = await confirmDialog('Verificar cédula', checkMessage + ' Continúa solo si coincide con el documento original.', 'Verificada contra el documento');
      if (!checked || !alive() || docInput.value.trim() !== v.patientDoc || docInput.dataset.dq === 'bloquea' || viewAsState.active) {
        if (alive()) focusField(docInput);
        return;
      }
    }
    if (isForeignDocument(v.patientDoc)) v.patientDoc = documentDigits(v.patientDoc);
    const amt = el('c_amt').value === '' ? null : Number(el('c_amt').value);
    if (S.service) {
      if (amt != null && Math.abs(amt - Number(S.service.amount)) >= 0.005) {
        const r = el('d_reason')?.value.trim() || '';
        if (r.length < 5) { fieldError(el('d_reason'), 'Indique el motivo (mínimo 5 caracteres)'); el('d_reason').focus(); return; }
        v.amount = amt; v.discrepancyReason = r;
      }
    } else if (S.catalogPick) {
      const mode = el('nc_mode').value;
      if (mode === 'bloquear') { toast('El servicio no está contratado para este médico con esta ARS. Corrija el servicio o elija otra opción.', 'bad'); el('nc_mode').focus(); return; }
      if (!(amt > 0)) { fieldError(el('c_amt'), 'Sin tarifa contractual: indique el monto'); el('c_amt').focus(); return; }
      v.amount = amt; v.notContracted = mode;
      if (mode === 'excepcion') {
        const r = el('nc_reason').value.trim();
        if (r.length < 10) { fieldError(el('nc_reason'), 'Mínimo 10 caracteres'); el('nc_reason').focus(); return; }
        v.exceptionReason = r;
      }
    }
    if (mobile.matches) {
      const snapshot = JSON.stringify([...new FormData(form)]);
      updateTotal();
      const confirmed = await confirmDialog('Revisar reclamación', html`
        <p><b>${v.patientName}</b> · NSS ${mask(v.member)}</p>
        <p>${selected('c_prov')} · ${selected('c_ars')}<br>${date(v.serviceDate)} · ${selected('c_mode')}</p>
        <p>${v.quantity} × ${S.service?.name || S.catalogPick?.name}</p>
        <p><b>Total a reclamar · ${el('c_total').value}</b></p>
        ${v.discrepancyReason ? html`<p>Se registrará una diferencia tarifaria.</p>` : ''}
        ${v.notContracted ? html`<p>${selected('nc_mode')}</p>` : ''}
        ${allowDuplicate ? html`<p>Se registrará como servicio distinto.</p>` : ''}
      `, 'Guardar reclamación');
      if (!confirmed || !alive() || viewAsState.active) return;
      if (snapshot !== JSON.stringify([...new FormData(form)])) {
        toast('Los datos cambiaron. Revisa la reclamación nuevamente.', 'warn');
        return;
      }
    }
    v.allowDuplicate = allowDuplicate;
    try {
      const r = await capturarConDiagnostico(v);   // I61: igual que captureClaim, con diagnóstico y avisos de calidad
      if (r.advertencias?.length) toast(`${r.folio} registrada con avisos: ${r.advertencias.map(issueText).join(' · ')}`);
      memory.clinic = v.clinic;
      if (cam.hayPendientes()) {
        const orgId = S.providers.find((p) => p.id === v.provider)?.organization_id;
        const up = await cam.subirPendientes(r, orgId);
        if (up.fallas.length) toast(`${r.folio} registrada, pero ${up.fallas.length === 1 ? 'una foto no se subió' : 'hubo fotos que no se subieron'}: ${up.fallas.join(' · ')} Abre la reclamación y súbelas desde su expediente.`, 'bad');
        else if (up.subidas) toast(`${up.subidas} ${up.subidas === 1 ? 'foto agregada' : 'fotos agregadas'} al expediente de ${r.folio}`, 'ok');
      }
      const authDate = el('c_authdate').value;
      if (authDate) { try { const { setClaimAuthorizationDate } = await import('../services/consultorio.js'); await setClaimAuthorizationDate(r.id, authDate); } catch (err) { toast(friendlyError(err), 'bad'); } }
      if (cita) {
        const { linkAppointmentClaim } = await import('../services/consultorio.js');
        await linkAppointmentClaim(cita.id, r.id);
        toast(`${r.folio} registrada · cita de ${cita.patient_name} atendida`, 'ok');
        cita = null; location.hash = '#/hoy'; return;
      }
      const [lbl] = claimStatus(r.status);
      toast(`${r.folio} registrada · ${lbl}${r.discrepancy ? ` · ${DISCREPANCY_STATUS[r.discrepancy]?.[0] || r.discrepancy}` : ''}`, r.status === 'pendiente_configuracion' ? 'bad' : 'ok');
      memory.sessionCount++;
      const badge = document.getElementById('sessCnt');
      if (badge) badge.textContent = `${memory.sessionCount} registrada${memory.sessionCount > 1 ? 's' : ''} esta sesión`;
      else { const s = document.createElement('span'); s.className = 'pill info'; s.id = 'sessCnt'; s.textContent = `${memory.sessionCount} registrada esta sesión`; main.querySelector('.page-head .toolbar')?.prepend(s); }
      const keep = el('c_keep').checked;
      const kept = keep ? { p: el('c_pat').value, n: el('c_nss').value, d: el('c_doc').value } : null;
      clearPatient();
      if (kept) { el('c_pat').value = kept.p; el('c_nss').value = kept.n; el('c_doc').value = kept.d; localDocHint(); }
      el('c_srv').value = ''; S.service = null; S.catalogPick = null; paint(el('srvInfo'), html``); paint(el('notContracted'), html``); el('c_amt').value = ''; drawDiff();
      if (S.services.length === 1) { el('c_srv').value = S.services[0].procedure_id; pickService(); }
      summaries(); focusField(kept ? el('c_auth') : el('c_pat'));
      loadRecent();
    } catch (err) {
      if (isForeignDocument(v.patientDoc) && err?.message?.includes('service_lines_patient_doc_check')) {
        docHint(foreignUnavailable, 'bloquea');
        focusField(docInput);
        return;
      }
      if (err?.code === '23505' && /duplicad/i.test(err.message || '')) {
        paint(el('dupBox'), html`<div class="dup-box" role="alert"><b>${err.message}</b><br>Revise que no esté registrando dos veces el mismo servicio.
          ${can('claims.duplicate', role) ? html`<div style="margin-top:6px"><button type="button" class="btn" id="dupOk">Es un servicio distinto: registrar de todos modos</button></div>` : html`<div class="small">Si es un servicio distinto, pida a Facturación que lo registre.</div>`}</div>`);
        el('dupOk')?.addEventListener('click', () => busy(el('dupOk'), () => save(true)));
        return;
      }
      toast(friendlyError(err), 'bad');
      if (err?.hint === 'calidad_dato') revisarDato();   // marca en cada casilla qué corregir
    }
  }

  const submitCapture = () => {
    if (viewAsState.active) { el('save').disabled = true; toast('Salga del modo soporte para registrar una reclamación.', 'warn'); return; }
    return busy(el('save'), () => save(false));
  };
  form.addEventListener('submit', (e) => { e.preventDefault(); submitCapture(); });
  form.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && (e.ctrlKey || e.metaKey)) { e.preventDefault(); submitCapture(); }
    if (e.key === 'Escape') { e.preventDefault(); clearPatient(); focusField(el('c_pat')); }
  });
  el('clear').addEventListener('click', async () => {
    if (el('c_pat').value && !(await confirmDialog('Limpiar', 'Se borrarán los datos del paciente en pantalla.', 'Limpiar'))) return;
    clearPatient(); focusField(el('c_pat'));
  });

  // ------------------------------------------------------------ lista lateral
  async function loadRecent() {
    const box = el('recent'); if (!box) return;
    try {
      const rows = await myRecentClaims(15);
      const ds = await dossierStatus(rows.map((r) => r.id)).catch(() => ({}));
      if (!alive()) return;
      paint(box, rows.length ? html`<div class="list">${rows.map((c) => { const [l, cl] = claimStatus(c.claim_status); return html`
        <a class="li" href="#/reclamaciones/${c.id}" style="text-decoration:none;color:inherit"><div class="b">
          <div class="t1"><span class="mono">${c.folio}</span> · ${c.patient_name}</div>
          <div class="t2">${c.service_name} · ${money(c.claimed)}${staff ? ` · ${c.provider_name}` : ''} · ${c.ars_name}</div>
          <div class="t2">${dateTime(c.created_at)} ${dossierPill(ds[c.id])}</div></div>
          <div style="text-align:right"><span class="pill ${cl}">${l}</span>${c.discrepancy_status ? html`<div><span class="pill ${DISCREPANCY_STATUS[c.discrepancy_status]?.[1] || ''}">${DISCREPANCY_STATUS[c.discrepancy_status]?.[0] || c.discrepancy_status}</span></div>` : ''}</div></a>`; })}</div>`
        : html`<p class="small muted">Aún no hay reclamaciones registradas hoy.</p>`);
    } catch (err) { paint(box, html`<div class="note bad">${friendlyError(err)}</div>`); }
  }

  if (memory.provider && memory.ars) loadServices();
  if (cita) {
    el('c_pat').value = cita.patient_name || ''; el('c_nss').value = cita.member_number || ''; el('c_auth').value = cita.authorization_number || ''; el('c_doc').value = cita.patient_doc || ''; localDocHint();
    el('c_authdate').value = cita.authorization_date || '';
    form.insertAdjacentHTML('afterbegin', `<div class="note info" id="citaNote">Registrando la atención de la cita de <b>${(cita.patient_name || '').replace(/[<>&"]/g, '')}</b>. Al guardar, la cita queda como atendida y vuelves a Trabajo de hoy.</div>`);
  }
  summaries(); updateTotal();
  if (mobile.matches && memory.provider && memory.ars && el('c_date').value) {
    el('c_coverage').previousElementSibling.setAttribute('aria-expanded', 'false');
  }
  loadRecent();
  (memory.provider ? (memory.ars ? el('c_pat') : el('c_ars')) : el('c_prov')).focus();
}
