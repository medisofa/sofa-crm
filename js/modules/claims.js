import { mountOpeningHistoryPicker, OPENING_ROLES } from './opening-history.js';
/**
 * SOFA · Reclamaciones individuales (Iteración 12, §12–§14 y §17).
 * Listado con filtros por estado, ubicación, médico, ARS y fechas; acciones masivas
 * (mover de estado con ubicación y responsable, auditar) y exportación CSV.
 *
 * 5.31.0 · TABS: subrutas del router. #/reclamaciones/captura pre-selecciona el grupo.
 */

/** Tabs internos navegables por URL — el router los detecta y pinta la barra. */
export const TABS = [
  { key: 'todas',    label: 'Todas',                default: true },
  { key: 'captura',  label: 'En captura' },
  { key: 'custodia', label: 'En SOFA' },
  { key: 'ars',      label: 'En la ARS' },
  { key: 'cobro',    label: 'Pagadas / glosadas' },
  { key: 'atencion', label: 'Atención' }
];
import { html, render as paint, $, $$, debounceSearch } from '../utils/dom.js';
import { loadInto, emptyView, toast, friendlyError, opt, busy, formDialog, fieldError } from '../utils/ui.js';
import { money, num, date, dateTime, todayISO } from '../utils/formatters.js';
import { claimStatus, CLAIM_GROUPS, CLAIM_STATUS, CLAIM_MOVE_LABELS, DISCREPANCY_STATUS } from '../utils/constants.js';
import { can, isStaff } from '../utils/permissions.js';
import { downloadCsv } from '../utils/filters.js';
import { CONFIG } from '../config.js';
import { pager } from '../utils/pager.js';
import { listPendingLots, mergeSubmissions } from '../services/submissions.js';
import { listClaims, getClaim, claimCounts, claimLocations, claimTransitions, captureProviders, activeArs, claimAuthorizationReview, claimDuplicateCandidates, reviewClaimDuplicate } from '../services/claims.js';

export async function render(main, ctx) {
  if (ctx.arg) { const m = await import('./claim.js'); return m.render(main, ctx); }
  const role = ctx.role;
  const staff = isStaff(role);
  const money_ = can('claims.money', role);
  // 5.31.0 · Si el router envía ctx.tab (subruta), usarlo como grupo inicial.
  const defaultGroup = ctx.tab || (role === 'auditor' ? 'custodia' : role === 'capturer' || role === 'client' ? 'captura' : 'todas');
  const st = { dossier: '', group: defaultGroup, status: '', location: '', providerId: '', arsId: '', q: '', from: '', to: '', submissionId: '', page: 0 };
  const sel = new Set();
  let lots = [];
  let hitIds = new Set(); let hitTotal = 0;
  let rows = []; let transitions = []; let locations = []; let dupMap = new Map(); let coreDupPairs = []; let cachedCounts = [];
  const pendingResolutionPairs = new Set();
  const resolutionKey = (a, b) => [a, b].sort().join(':');

  paint(main, html`
    <div class="page-head"><div class="t"><h2>Reclamaciones</h2>
      <p>Cada servicio es una reclamación con folio, estado, ubicación física y responsable propios.</p></div>
      <div class="toolbar" style="margin:0">
        ${can('claims.capture', role) ? html`<a class="btn primary" href="#/captura">+ Captura rápida</a>` : ''}
        <button type="button" class="btn" id="manage-duplicates" aria-controls="coreDup authorizationReview">Gestionar duplicados</button>
        <button class="btn" id="csv">Exportar CSV</button></div></div>
    <div class="grid kpis" id="k"></div>
    <div id="funnel"></div>
    <div class="tabs" id="tabs" role="group" aria-label="Grupo" style="margin-top:14px"></div>
    <!-- 5.70.0 · Filtros reorganizados: buscador en línea propia (ancho completo),
         los 6–8 filtros discretos en un grid responsive (2–6 columnas según ancho),
         y chips arriba con los filtros activos para quitarlos de un clic. -->
    <style>
      .claims-filters { display: grid; grid-template-columns: repeat(auto-fit, minmax(170px, 1fr)); gap: 8px; margin: 10px 0 10px; }
      .claims-filters .input { width: 100%; max-width: 100%; }
      .claims-active-filters { display: flex; flex-wrap: wrap; align-items: center; gap: 6px; margin-bottom: 10px; }
      .claims-active-filters:empty { display: none; }
      .claims-chip { display: inline-flex; align-items: center; gap: 6px; padding: 4px 10px; border-radius: 999px; background: var(--surface-2); border: 1px solid var(--line); font-size: 12.5px; color: var(--ink-2); }
      .claims-chip > b { color: var(--ink-1); font-weight: 600; }
      .claims-chip .x { background: none; border: 0; cursor: pointer; padding: 0 0 0 2px; color: var(--ink-3); font-size: 16px; line-height: 1; }
      .claims-chip .x:hover { color: var(--bad); }
      .claims-chip-clear { padding: 4px 10px; border-radius: 999px; background: transparent; border: 1px dashed var(--line); font-size: 12.5px; cursor: pointer; color: var(--ink-2); }
      .claims-chip-clear:hover { color: var(--bad); border-color: var(--bad); }
    </style>
    <div class="toolbar" style="margin-bottom:0">
      <label class="sr-only" for="q">Buscar</label>
      <input class="input grow" id="q" type="search" placeholder="Folio, paciente, NSS, autorización o radicación">
    </div>
    <div class="claims-filters" role="group" aria-label="Filtros">
      <label class="sr-only" for="fs">Estado</label><select class="input" id="fs"><option value="">Todos los estados</option>${Object.entries(CLAIM_STATUS).map(([k, [l]]) => opt(k, l))}</select>
      <label class="sr-only" for="fl">Ubicación</label><select class="input" id="fl"><option value="">Todas las ubicaciones</option></select>
      <label class="sr-only" for="fp">Médico</label><select class="input" id="fp"><option value="">Todos los médicos</option></select>
      <label class="sr-only" for="fa">ARS</label><select class="input" id="fa"><option value="">Todas las ARS</option></select>
      ${staff ? html`<label class="sr-only" for="fr">Lote</label><select class="input" id="fr"><option value="">Lote: todos</option></select>` : ''}
      <label class="sr-only" for="fx">Expediente</label><select class="input" id="fx"><option value="">Expediente: todos</option><option value="incompleto">Expediente incompleto</option><option value="completo">Expediente completo o con excepción</option></select>
      <label class="sr-only" for="ff">Desde</label><input class="input" id="ff" type="date" max="${todayISO()}" title="Servicio desde">
      <label class="sr-only" for="ft">Hasta</label><input class="input" id="ft" type="date" max="${todayISO()}" title="Servicio hasta">
    </div>
    <div id="activeFilters" class="claims-active-filters no-print" role="status" aria-live="polite" aria-label="Filtros activos"></div>
    <div id="lote" class="no-print" role="status"></div>
    <div id="bulk" class="no-print"></div>
    <div id="coreDup" role="region" aria-label="Gestión de reclamaciones duplicadas" tabindex="-1"></div>
    <div id="authorizationReview"></div>
    <div id="l"></div><div id="opening-history-claims"></div>`);
  if (OPENING_ROLES.includes(role)) {
    const slot = $('#opening-history-claims', main); const prior = document.createElement('details'); prior.className = 'card';
    const summary = document.createElement('summary'); summary.textContent = 'Reclamaciones y pagos anteriores al inicio SOFA'; const body = document.createElement('div');
    prior.append(summary, body); slot.append(prior); let mounted = false;
    prior.addEventListener('toggle', () => { if (prior.open && !mounted) { mounted = true; mountOpeningHistoryPicker(body, ctx); } });
  }

  const drawTabs = () => {
    paint($('#tabs', main), html`${Object.entries(CLAIM_GROUPS).map(([k, g]) => html`<button data-g="${k}" aria-pressed="${st.group === k && !st.status}">${g.label}</button>`)}`);
    $$('[data-g]', $('#k', main)).forEach((b) => b.setAttribute('aria-pressed', String(st.group === b.dataset.g && !st.status)));
  };
  drawTabs();
  // 5.70.0 · Pinta chips iniciales (normalmente vacíos; cubre el caso de un deep-link con estado).
  // Se define más abajo, pero `render` continúa async y drawActiveFilters ya existe para cuando corre.
  queueMicrotask(() => { if ($('#activeFilters', main)) drawActiveFilters(); });
  Promise.all([claimLocations(), claimTransitions(), captureProviders({ realOnly: staff }), activeArs()]).then(([locs, trans, provs, ars]) => {
    locations = locs; transitions = trans;
    if (!$('#fl', main)) return;   // el usuario ya salió de la pantalla
    paint($('#fl', main), html`<option value="">Todas las ubicaciones</option>${locs.map((l) => opt(l.code, l.name))}`);
    paint($('#fp', main), html`<option value="">Todos los médicos</option>${provs.map((p) => opt(p.id, p.full_name))}`);
    paint($('#fa', main), html`<option value="">Todas las ARS</option>${ars.map((a) => opt(a.id, a.name))}`);
    drawBulk();
  }).catch((e) => toast(friendlyError(e), 'bad'));

  /** 5.70.0 · Chips de filtros activos: un chip por cada filtro con valor,
   *  con botón ✕ que lo limpia y recarga. Muestra "Limpiar todo" con 2+ chips. */
  const DOSSIER_LABELS = { incompleto: 'Expediente incompleto', completo: 'Expediente completo o con excepción' };
  function selectedOptionText(selectId) {
    const el = $(selectId, main);
    if (!el) return '';
    const opt = el.options[el.selectedIndex];
    return opt ? opt.textContent.trim() : '';
  }
  function clearFilter(key) {
    const resetMap = {
      q: '#q', status: '#fs', location: '#fl', providerId: '#fp', arsId: '#fa',
      submissionId: '#fr', dossier: '#fx', from: '#ff', to: '#ft'
    };
    st[key] = ''; st.page = 0;
    const el = $(resetMap[key], main); if (el) el.value = '';
    if (key === 'status') drawTabs();
    if (key === 'submissionId') drawLot();
    sel.clear(); drawBulk(); drawActiveFilters(); load();
  }
  function clearAllFilters() {
    ['q','status','location','providerId','arsId','submissionId','dossier','from','to'].forEach((k) => { st[k] = ''; });
    st.page = 0;
    ['#q','#fs','#fl','#fp','#fa','#fr','#fx','#ff','#ft'].forEach((s) => { const el = $(s, main); if (el) el.value = ''; });
    sel.clear(); drawTabs(); drawLot(); drawBulk(); drawActiveFilters(); load();
  }
  function drawActiveFilters() {
    const box = $('#activeFilters', main); if (!box) return;
    const chips = [];
    if (st.q) chips.push({ key: 'q', label: 'Búsqueda', value: st.q });
    if (st.status) chips.push({ key: 'status', label: 'Estado', value: (CLAIM_STATUS[st.status]?.[0]) || st.status });
    if (st.location) chips.push({ key: 'location', label: 'Ubicación', value: selectedOptionText('#fl') || st.location });
    if (st.providerId) chips.push({ key: 'providerId', label: 'Médico', value: selectedOptionText('#fp') || st.providerId });
    if (st.arsId) chips.push({ key: 'arsId', label: 'ARS', value: selectedOptionText('#fa') || st.arsId });
    if (st.submissionId) chips.push({ key: 'submissionId', label: 'Lote', value: selectedOptionText('#fr') || st.submissionId });
    if (st.dossier) chips.push({ key: 'dossier', label: 'Expediente', value: DOSSIER_LABELS[st.dossier] || st.dossier });
    if (st.from) chips.push({ key: 'from', label: 'Desde', value: date(st.from) });
    if (st.to) chips.push({ key: 'to', label: 'Hasta', value: date(st.to) });
    paint(box, chips.length
      ? html`${chips.map((c) => html`<span class="claims-chip"><b>${c.label}:</b> ${c.value} <button type="button" class="x" aria-label="Quitar filtro ${c.label}" data-clear-filter="${c.key}">×</button></span>`)}${chips.length >= 2 ? html`<button type="button" class="claims-chip-clear" id="clearAllFilters">Limpiar todo</button>` : ''}`
      : html``);
  }

  /** Resumen del lote elegido y paso a su radicación, donde se valida y se radica. */
  function drawLot() {
    const box = $('#lote', main); if (!box) return;
    const lot = lots.find((l) => l.id === st.submissionId);
    paint(box, lot ? html`<div class="card" style="display:flex;gap:12px;align-items:center;flex-wrap:wrap;margin-bottom:10px">
      <div style="flex:1 1 260px"><b class="mono">${lot.folio}</b> · ${lot.provider_name || lot.client_name || ''} · ${lot.period || ''}
        <div class="small muted">Reclamado ${money(lot.claimed)}. Revisa las reclamaciones de abajo y continúa en la radicación para validarla y radicarla.</div></div>
      <a class="btn primary" href="#/radicaciones/${lot.id}">Pasar a radicación</a></div>` : html``);
  }
  if (staff) listPendingLots({ realOnly: true }).then((list_) => {
    lots = list_;
    if (!$('#fr', main)) return;
    paint($('#fr', main), html`<option value="">${lots.length ? 'Lote: todos' : 'No hay lotes por radicar'}</option>${lots.map((l) => opt(l.id, `${l.folio} · ${l.provider_name || l.client_name || ''} · ${l.period || ''}`))}`);
    drawBulk();
  }).catch((e) => toast(friendlyError(e), 'bad'));

  claimCounts({ realOnly: staff }).then((all) => {
    if (!$('#k', main)) return;
    const c = (list) => all.filter((r) => list.includes(r.claim_status)).reduce((t, r) => t + Number(r.cnt), 0);
    paint($('#k', main), html`
      <button type="button" class="kpi claim-kpi-filter" data-g="captura" aria-pressed="${st.group === 'captura' && !st.status}"><span class="l">En captura / por retirar</span><span class="v">${num(c(CLAIM_GROUPS.captura.statuses))}</span></button>
      <button type="button" class="kpi claim-kpi-filter" data-g="custodia" aria-pressed="${st.group === 'custodia' && !st.status}"><span class="l">En SOFA / validación</span><span class="v">${num(c(CLAIM_GROUPS.custodia.statuses))}</span></button>
      <button type="button" class="kpi claim-kpi-filter" data-g="ars" aria-pressed="${st.group === 'ars' && !st.status}"><span class="l">En la ARS</span><span class="v">${num(c(CLAIM_GROUPS.ars.statuses))}</span></button>
      <button type="button" class="kpi claim-kpi-filter" data-g="atencion" aria-pressed="${st.group === 'atencion' && !st.status}"><span class="l">Requieren atención</span><span class="v" style="${c(CLAIM_GROUPS.atencion.statuses) ? 'color:var(--bad)' : ''}">${num(c(CLAIM_GROUPS.atencion.statuses))}</span><span class="h">Sin configurar, con inconsistencia o devueltas</span></button>`);
    cachedCounts = all; drawFunnel();
  }).catch(() => { toast('No se pudieron cargar los conteos', 'warn'); });

  /** Pipeline progresivo con callouts de próximo paso accionable */
  function drawFunnel() {
    const funnel = $('#funnel', main); if (!funnel) return;
    const c = (ss) => cachedCounts.filter((r) => ss.includes(r.claim_status)).reduce((t, r) => t + Number(r.cnt), 0);
    const TAB_STEP = { captura: 0, custodia: 1, ars: 2, cobro: 3 };
    const cur = TAB_STEP[st.group] ?? -1;
    const STEPS = [
      { group: 'captura', label: 'Captura',  ss: CLAIM_GROUPS.captura.statuses },
      { group: 'custodia', label: 'En SOFA',  ss: CLAIM_GROUPS.custodia.statuses },
      { group: 'ars', label: 'En ARS',   ss: CLAIM_GROUPS.ars.statuses },
      { group: 'cobro', label: 'Cobradas', ss: CLAIM_GROUPS.cobro.statuses },
    ];
    const listaPR = c(['lista_para_radicar']);
    const inconsist = c(['con_inconsistencia']);
    const devueltas = c(['devuelta']);
    const hasNote = listaPR || inconsist || devueltas;
    paint(funnel, html`
      <ul class="stepper" aria-label="Flujo de reclamaciones" style="margin-bottom:${hasNote ? '8px' : '14px'}">
        ${STEPS.map((s, i) => {
          const n = c(s.ss); const done = cur > -1 && i < cur; const now = i === cur;
          return html`<li class="${done ? 'done' : now ? 'now' : ''}" title="${s.label}: ${num(n)} reclamaciones"><button type="button" class="claim-step-filter" data-g="${s.group}" aria-pressed="${now && !st.status}">${s.label} · <b>${num(n)}</b></button></li>`;
        })}
      </ul>
      ${listaPR && can('submissions.send', role) ? html`<div class="note ok" style="display:flex;align-items:center;gap:10px;margin-bottom:14px">
        <div style="flex:1"><b>${num(listaPR)} lista${listaPR > 1 ? 's' : ''} para radicar</b> — cada una ya está en un lote: selecciónalas para abrirlo, registrar la factura fiscal y radicar.</div>
        <a class="btn" href="#/radicaciones">Ir a radicaciones →</a>
      </div>` : false}
      ${inconsist ? html`<div class="note warn" style="display:flex;align-items:center;gap:10px;margin-bottom:14px">
        <div style="flex:1"><b>${num(inconsist)} con inconsistencia</b> — revisar y corregir antes de radicar.</div>
        <button class="btn" id="filter-inc">Ver inconsistencias</button>
      </div>` : false}
      ${devueltas && !listaPR ? html`<div class="note bad" style="display:flex;align-items:center;gap:10px;margin-bottom:14px">
        <div style="flex:1"><b>${num(devueltas)} devuelta${devueltas > 1 ? 's' : ''} por la ARS</b> — verificar motivo y reenviar.</div>
        <button class="btn" id="filter-dev">Ver devueltas</button>
      </div>` : false}
    `);
    $('#filter-inc', funnel)?.addEventListener('click', () => { st.status = 'con_inconsistencia'; $('#fs', main).value = 'con_inconsistencia'; st.page = 0; drawTabs(); drawFunnel(); drawActiveFilters(); load(); });
    $('#filter-dev', funnel)?.addEventListener('click', () => { st.status = 'devuelta'; $('#fs', main).value = 'devuelta'; st.page = 0; drawTabs(); drawFunnel(); drawActiveFilters(); load(); });
  }

  /** Acciones masivas: solo las transiciones que el rol puede hacer desde TODOS los estados seleccionados */
  /** Lotes pendientes de la selección que pueden unirse (mismo cliente, médico, ARS y plan); el más reciente primero. */
  function mergeable(chosen) {
    const picked = lots.filter((l) => chosen.some((r) => r.submission_id === l.id)).sort((a, b) => b.period.localeCompare(a.period));
    const key = (l) => [l.organization_id, l.provider_id, l.ars_id, l.plan_id].join('|');
    return can('submissions.merge', role) && picked.length > 1 && new Set(picked.map(key)).size === 1 ? picked : null;
  }

  function drawBulk() {
    const box = $('#bulk', main);
    if (!box) return;   // el usuario ya salió de la pantalla (la recarga terminó después)
    if (!sel.size) { paint(box, html``); return; }
    const chosen = rows.filter((r) => sel.has(r.id));
    const fromSet = [...new Set(chosen.map((r) => r.claim_status))];
    const targets = [...new Set(transitions.filter((t) => t.allowed_roles.includes(role)).map((t) => t.to_code))]
      .filter((to) => fromSet.every((f) => transitions.some((t) => t.from_code === f && t.to_code === to && t.allowed_roles.includes(role))));
    const auditable = can('claims.audit', role) && chosen.every((r) => ['retirada', 'en_validacion', 'con_inconsistencia', 'validada'].includes(r.claim_status));
    paint(box, html`<div class="note" style="display:flex;gap:8px;flex-wrap:wrap;align-items:center">
      <b>${num(sel.size)} seleccionadas</b>
      ${targets.map((to) => html`<button class="btn" data-bulk="${to}">${CLAIM_MOVE_LABELS[to] || claimStatus(to)[0]}</button>`)}
      ${auditable ? html`<button class="btn primary" data-audit>Auditar selección</button>` : ''}
      ${can('claims.resubmit', role) && chosen.every((r) => r.claim_status === 'devuelta') && new Set(chosen.map((r) => r.submission_id)).size === 1 ? html`<button class="btn primary" data-rs>Reenviar en radicación complementaria</button>` : ''}
      ${(() => {
        // 5.69.1 · Mostrar "Pasar a radicación" para TODOS los roles: la ruta
        // #/radicaciones tiene roles: ALL en permissions.js, así que cualquier
        // selección que ya tenga lote debe poder saltar directo a su radicación
        // (antes solo staff lo veía y además dependía de `lots`, que solo se
        // carga para staff — para capturer/client/auditor no aparecía nada).
        const bySub = new Map();
        for (const r of chosen) {
          if (!r.submission_id) continue;
          const e = bySub.get(r.submission_id);
          if (e) e.count++;
          else bySub.set(r.submission_id, { folio: r.submission_folio || r.submission_id.slice(0, 8), count: 1 });
        }
        return [...bySub.entries()].map(([id, { folio, count }]) =>
          html`<a class="btn primary" href="#/radicaciones/${id}">Pasar ${folio} a radicación (${num(count)})</a>`);
      })()}
      ${mergeable(chosen) ? html`<button class="btn" data-merge>Unir en una radicación</button>` : ''}
      ${chosen.some((r) => r.submission_id) ? html`<span class="small muted">Estas reclamaciones ya tienen lote; cada lote se radica completo.</span>` : ''}
      ${can('dossier.exception', role) && chosen.some((r) => !r.dossier_ok) ? html`<button class="btn" data-dx>Excepción de expediente</button>` : ''}
      ${!targets.length && !auditable && !(can('dossier.exception', role) && chosen.some((r) => !r.dossier_ok)) ? html`<span class="small muted">No hay una acción común para los estados seleccionados.</span>` : ''}
      <button class="btn" data-clear>Quitar selección</button></div>`);
  }

  function coreMatch(d) {
    const m = new Set(d?.matched_fields || []);
    return m.has('NSS') && m.has('Fecha servicio') && m.has('Fecha autorización');
  }

  function uniquePairs(rows = []) {
    const seen = new Set();
    return rows.filter((d) => {
      const k = [d.line_id, d.other_line_id].sort().join(':');
      if (seen.has(k)) return false;
      seen.add(k); return true;
    });
  }

  const reviewLabels = { ambas_validas: 'Ambas válidas', duplicado_confirmado: 'Duplicado confirmado', dato_corregido: 'Dato corregido', no_duplicado: 'No es duplicado' };

  function duplicateComparison(d) {
    return html`<div class="dup-comparison" aria-label="Comparación de reclamaciones">
      ${[
        { id: d.line_id, folio: d.folio, service: d.service_name, authorization: d.authorization_number },
        { id: d.other_line_id, folio: d.other_folio, service: d.other_service_name, authorization: d.other_authorization_number }
      ].map((r, i) => html`<section class="dup-claim">
        <h3>Reclamación ${i + 1}</h3>
        <a class="mono" href="#/reclamaciones/${r.id}">${r.folio || r.id.slice(0, 8)}</a>
        <dl><div><dt>Servicio</dt><dd>${r.service || 'Sin servicio indicado'}</dd></div>
          <div><dt>Autorización</dt><dd>${r.authorization || 'Sin autorización indicada'}</dd></div></dl>
      </section>`)}
    </div>`;
  }

  async function comparisonDetail(lineA, lineB) {
    const [a, b] = await Promise.all([getClaim(lineA), getClaim(lineB)]);
    if (!a || !b) throw new Error('Una de las reclamaciones ya no está disponible para comparar.');
    const fields = [
      ['Cliente', 'client_name'], ['ARS', 'ars_name'], ['Paciente', 'patient_name'],
      ['NSS / afiliado', 'member_number'], ['Autorización', 'authorization_number'],
      ['Fecha de servicio', 'service_date', date], ['Fecha de autorización', 'authorization_date', date],
      ['Procedimiento', 'service_name'], ['Estado', 'claim_status', (value) => claimStatus(value)[0]],
      ['Radicación', 'submission_folio']
    ];
    if (money_) fields.push(['Monto reclamado', 'claimed', money], ['Pago registrado', 'paid', money]);
    const missing = (value) => value == null || String(value).trim() === '';
    const comparison = fields.map(([label, key, format = (value) => value]) => {
      const left = a[key], right = b[key];
      const state = missing(left) || missing(right) ? 'Por verificar'
        : String(left).trim() === String(right).trim() ? 'Coincide' : 'Diferencia';
      return { label, state, left: missing(left) ? '—' : format(left), right: missing(right) ? '—' : format(right) };
    });
    const folio = (c) => html`<a href="#/reclamaciones/${c.id}">${c.folio || c.id}</a>`;
    return html`
      <label><input type="checkbox" data-compare-filter> Solo diferencias y datos por verificar</label>
      <div class="table-wrap"><table class="t" aria-label="Comparación de reclamaciones">
        <thead><tr><th scope="col">Campo</th><th scope="col">${folio(a)}</th><th scope="col">${folio(b)}</th></tr></thead>
        <tbody>${comparison.map(({ label, state, left, right }) => html`
          <tr data-compare-state="${state}">
            <th scope="row">${label}<br><span class="pill ${state === 'Coincide' ? 'ok' : state === 'Diferencia' ? 'warn' : 'info'}">${state}</span></th>
            <td>${left}</td><td>${right}</td>
          </tr>`)}</tbody>
      </table></div>`;
  }

  function bindComparisonFilter(form) {
    const filter = $('[data-compare-filter]', form);
    filter.addEventListener('change', () => {
      $$('[data-compare-state="Coincide"]', form).forEach((row) => { row.hidden = filter.checked; });
    });
  }

  function drawCoreDuplicates() {
    const box = $('#coreDup', main); if (!box) return;
    const pairs = uniquePairs(coreDupPairs.filter(coreMatch));
    if (!pairs.length) {
      paint(box, html`<div class="note ok" style="margin-bottom:12px"><b>Control de coincidencias:</b> no se detectaron reclamaciones con NSS + fecha de servicio + fecha de autorización iguales.</div>`);
      return;
    }
    paint(box, html`<section class="dup-card" aria-label="Posibles duplicados">
      <div class="dup-card-head">
        <div class="t"><h2>Coincidencias exactas · NSS + fechas</h2>
          <p>Mismo NSS y mismas fechas de servicio y autorización. Compara cada par antes de radicar: una coincidencia no confirma un duplicado.</p></div>
        <span class="pill warn">${pairs.length} ${pairs.length === 1 ? 'par' : 'pares'}</span>
      </div>
      ${pairs.map((d) => html`<article class="dup-group">
        <div class="dup-group-head">
          <strong class="dup-group-patient">${d.patient_name}</strong>
          <span class="pill ${d.blocks_radicacion ? 'warn' : d.review_decision ? 'info' : 'warn'}">${d.review_decision ? `${reviewLabels[d.review_decision] || d.review_decision}${d.blocks_radicacion ? ' · requiere gestión' : ' · decisión registrada'}` : 'Pendiente de revisión'}</span>
          ${d.blocks_radicacion ? html`<span class="pill bad">Bloquea radicación</span>` : html`<span class="pill info">Sin bloqueo en la comprobación actual</span>`}
          ${d.resolution_request_status === 'pendiente' || pendingResolutionPairs.has(resolutionKey(d.line_id, d.other_line_id)) ? html`<span class="pill warn">Exclusión solicitada · pendiente</span>` : ''}
        </div>
        <div class="dup-group-meta">
          <div><b>NSS:</b> ${d.member_number || '—'}</div>
          <div><b>Fecha de servicio:</b> ${date(d.service_date)}</div>
          <div><b>Fecha de autorización:</b> ${date(d.authorization_date)}</div>
        </div>
        ${duplicateComparison(d)}
        <div class="dup-suggest"><b>${d.review_decision ? 'Próximo paso:' : 'Revisión necesaria:'}</b> ${d.review_decision === 'duplicado_confirmado' ? 'La revisión confirma el duplicado, pero no corrige las reclamaciones. Abre la ficha que corresponda o solicita al responsable gestionar la exclusión; después vuelve a comprobar.' : 'Compara los datos de ambas reclamaciones. Abre la ficha para corregir datos o registra una solicitud de gestión; ninguna reclamación se modifica automáticamente.'}</div>
        ${d.blocks_radicacion ? html`<p class="dup-resolution-note">Registrar una decisión o solicitar exclusión no equivale a resolver este bloqueo. «Marcar retirada» solo registra el retiro físico.</p>` : ''}
        <div class="dup-actions"><span class="small muted">La revisión queda registrada en la bitácora.</span>
          <button type="button" class="btn primary" data-core-resolve="${d.line_id}" data-core-other="${d.other_line_id}">${d.review_decision === 'duplicado_confirmado' ? 'Gestionar duplicado' : 'Corregir o solicitar gestión'}</button>
          <button type="button" class="btn" data-core-review="${d.line_id}" data-core-other="${d.other_line_id}" aria-label="${`Comparar y revisar ${d.folio || d.line_id} y ${d.other_folio || d.other_line_id}`}">${d.review_decision ? 'Ver o actualizar revisión' : 'Comparar y revisar'}</button>
        </div>
      </article>`)}
    </section>`);
  }

  async function loadCoreDuplicates() {
    const box = $('#coreDup', main);
    paint(box, html`<div class="note" role="status">Buscando coincidencias por NSS y fechas…</div>`);
    try {
      if (staff) {
        const real = await listClaims({ realOnly: true, page: 0, size: 1000 });
        coreDupPairs = real.data.length ? await claimDuplicateCandidates(real.data.map((x) => x.id), null) : [];
      } else coreDupPairs = await claimDuplicateCandidates(null, null);
      drawCoreDuplicates();
      return true;
    } catch (e) {
      coreDupPairs = [];
      if (!$('#coreDup', main)) return;
      paint(box, html`<div class="note bad" role="alert"><b>No se pudieron comprobar las coincidencias.</b>
        <p>${friendlyError(e)}</p><button type="button" class="btn" data-retry-duplicates>Reintentar comprobación</button></div>`);
      return false;
    }
  }

  const authorizationReview = $('#authorizationReview', main);
  async function loadAuthorizationReview() {
    paint(authorizationReview, html`<p role="status">Comprobando números de autorización…</p>`);
    try {
      const pairs = await claimAuthorizationReview();
      paint(authorizationReview, html`<section class="dup-card">
        <h2>Coincidencias por número de autorización</h2>
        ${pairs.length ? html`<ul>${pairs.map((pair) => html`<li>
          <b>${pair.different_patient ? 'Autorización en fichas de pacientes distintas' : 'Posible duplicado · mismo paciente y fecha de servicio'}</b>
          <a href="#/reclamaciones/${pair.line_id}">${pair.folio || pair.line_id}</a> (${date(pair.service_date)})
          · <a href="#/reclamaciones/${pair.other_line_id}">${pair.other_folio || pair.other_line_id}</a> (${date(pair.other_service_date)})
          <button type="button" class="btn" data-compare-line="${pair.line_id}" data-compare-other="${pair.other_line_id}">Comparar folios</button>
        </li>`)}</ul>` : html`<p>Sin coincidencias por número de autorización para las reclamaciones visibles.</p>`}
      </section>`);
    } catch (error) {
      paint(authorizationReview, html`<p role="alert">No se pudo comprobar el número de autorización. ${friendlyError(error)}</p>`);
    }
  }

  authorizationReview.addEventListener('click', (event) => {
    const button = event.target.closest('[data-compare-line]');
    if (!button) return;
    busy(button, async () => {
      const comparison = await comparisonDetail(button.dataset.compareLine, button.dataset.compareOther);
      await formDialog({
        title: 'Comparar folios', submitLabel: 'Cerrar', wide: true,
        body: html`<p>Coteja el titular y el número de autorización con el expediente original.</p>${comparison}`,
        onOpen: bindComparisonFilter,
        onSubmit: () => true
      });
    }).catch((error) => toast(friendlyError(error), 'bad'));
  });

  const list = $('#l', main);
  $('#manage-duplicates', main).addEventListener('click', () => {
    const panel = $('#coreDup', main);
    panel.scrollIntoView({ block: 'start' });
    panel.focus({ preventScroll: true });
    loadAuthorizationReview();
  });
  loadCoreDuplicates();
  const load = () => loadInto(list, async () => {
    // 5.43.1 · La búsqueda no oculta nada: la lista base se carga sin filtrar por texto y las
    // coincidencias se colocan de primeras (página 1) con la marca «Coincide».
    const term = (st.q || '').trim();
    const res = await listClaims({ ...st, q: '', size: CONFIG.PAGE_SIZE, realOnly: staff });
    let found = new Set(); let total = 0;
    if (term) {
      const hits = await listClaims({ ...st, q: term, page: 0, size: 50, realOnly: staff });
      total = hits.count; found = new Set(hits.data.map((x) => x.id));
      if (st.page === 0) res.data = [...hits.data, ...res.data.filter((x) => !found.has(x.id))];
    }
    const dups = res.data.length ? await claimDuplicateCandidates(res.data.map((x) => x.id), null) : [];
    return { ...res, dups, term, found, total };
  }, (res) => {
    rows = res.data; dupMap = new Map();
    (res.dups || []).forEach((d) => { const a = dupMap.get(d.line_id) || []; a.push(d); dupMap.set(d.line_id, a); }); [...sel].forEach((id) => { if (!rows.some((r) => r.id === id)) sel.delete(id); }); drawBulk();
    hitIds = res.found; hitTotal = res.total;
    const pinned = st.page === 0 && hitTotal > 0;
    return html`${res.term ? (hitTotal
      ? html`<div class="note info search-hit-note" role="status"><b>${num(hitTotal)} coincidencia${hitTotal > 1 ? 's' : ''}</b> con «${res.term}»${pinned ? ' arriba, resaltada' + (hitTotal > 1 ? 's' : '') : ' (están en la primera página)'}. Las demás reclamaciones siguen disponibles para seleccionar.${hitTotal > 50 ? ' Se muestran las primeras 50.' : ''}</div>`
      : html`<div class="note warn search-hit-note" role="status"><b>Sin coincidencias</b> con «${res.term}» en este filtro. Se muestran todas las reclamaciones.</div>`) : ''}<div class="table-wrap"><table class="t cards"><thead><tr>
      <th><label class="sr-only" for="all">Seleccionar todas</label><input type="checkbox" id="all"></th>
      <th>Folio</th><th>Servicio</th><th>Paciente</th><th>Duplicado</th>${staff || rows.some((r) => r.provider_name) ? html`<th>Médico · ARS</th>` : ''}<th class="n">Reclamado</th><th>Estado</th><th class="n">Avance</th><th>Expediente</th><th>Dónde está · responsable</th>${money_ ? html`<th class="n">Saldo</th>` : ''}</tr></thead>
    <tbody>${rows.map((c) => { const [l, cl] = claimStatus(c.claim_status); return html`<tr data-id="${c.id}" style="cursor:pointer" class="${hitIds.has(c.id) ? 'search-hit' : ''}">
      <td data-l="Seleccionar"><input type="checkbox" data-sel="${c.id}" ${sel.has(c.id) ? 'checked' : ''} aria-label="Seleccionar ${c.folio}"></td>
      <td data-l="Folio"><a href="#/reclamaciones/${c.id}"><b class="mono">${c.folio}</b></a>${hitIds.has(c.id) ? html` <span class="pill info">Coincide</span>` : ''}<div class="small muted">${date(c.service_date)}</div>${c.submission_folio ? html`<div class="small muted mono">${c.submission_folio}</div>` : ''}</td>
      <td data-l="Servicio" title="${c.service_name}">${c.service_name}<div class="small muted">${[c.simon && `SIMON ${c.simon}`, c.cups && `CUPS ${c.cups}`].filter(Boolean).join(' · ') || 'Sin códigos'}</div></td>
      <td data-l="Paciente" title="${c.patient_name}">${c.patient_name}<div class="small muted">NSS ${c.member_number || '—'}${c.authorization_number ? ` · Aut. ${c.authorization_number}` : ''}</div></td>
      <td data-l="Duplicado"><div class="dup-cell">${(() => {
        const d = (dupMap.get(c.id) || [])[0];
        if (!d) return html`<span class="pill ok">Sin coincidencias</span>`;
        const exactCore = coreMatch(d);
        const cls = d.blocks_radicacion ? 'bad' : d.review_decision ? 'ok' : 'warn';
        const label = d.review_decision ? 'Revisado' : exactCore ? '3/3 iguales' : d.risk === 'critico' ? 'Crítico' : d.risk === 'alto' ? 'Alto' : 'Posible';
        return html`<span class="pill ${cls}">${label}</span>
          <div class="small muted">${(d.matched_fields || []).join(' · ')}</div>
          <div class="small">${d.suggested_solution}</div>
          <button class="btn sm" data-review-dup="${d.line_id}" data-other="${d.other_line_id}">Revisar</button>`;
      })()}</div></td>
      <td data-l="Médico · ARS">${c.provider_name}<div class="small muted">${c.ars_name}</div></td>
      <td data-l="Reclamado" class="n">${money(c.claimed)}${c.tariff_amount != null && Math.abs(Number(c.claimed) - Number(c.tariff_amount) * 1) > 0.005 && c.discrepancy_status ? html`<div><span class="pill ${DISCREPANCY_STATUS[c.discrepancy_status]?.[1] || ''}" title="Tarifa contractual ${money(c.tariff_amount)}">${DISCREPANCY_STATUS[c.discrepancy_status]?.[0] || ''}</span></div>` : ''}${!c.contracted ? html`<div><span class="pill bad">No contratado</span></div>` : ''}</td>
      <td data-l="Estado"><span class="pill ${cl}" title="${l} desde ${dateTime(c.status_changed_at)}">${l}</span>${c.billing_channel === 'via_clinica' ? html`<span class="pill" style="background:var(--info-bg,#e0f0ff);color:var(--info,#0066cc);font-size:0.72rem;margin-left:4px" title="La clínica cobra a la ARS por el médico">Vía clínica</span>` : ''}<div class="small muted">${dateTime(c.status_changed_at)}</div></td>
      <td data-l="Avance" class="n"><div class="ac-progress" role="progressbar" aria-valuenow="${c.avance ?? 0}" aria-valuemin="0" aria-valuemax="100" aria-label="Avance ${c.avance ?? 0}%" title="${c.avance ?? 0}%"><div style="width:${c.avance ?? 0}%;background:${(c.avance ?? 0) >= 100 ? 'var(--ok)' : (c.avance ?? 0) >= 68 ? 'var(--info,#3b82f6)' : (c.avance ?? 0) >= 45 ? 'var(--warning,#f59e0b)' : 'var(--ok)'}"></div></div><div class="small muted" style="text-align:center">${c.avance ?? 0}%</div></td>
      <td data-l="Expediente">${c.dossier_ok ? (c.dossier_missing ? html`<span class="pill warn">Con excepción</span>` : html`<span class="pill ok">Completo</span>`) : html`<span class="pill bad">Faltan ${c.dossier_missing}</span>`}</td>
      <td data-l="Dónde está">${c.location_name || '—'}<div class="small muted">${c.custodian_name || 'Sin responsable asignado'}</div><div class="small">→ ${c.next_step}</div></td>
      ${money_ ? html`<td data-l="Saldo" class="n">${['radicada', 'en_proceso_ars', 'pago_parcial', 'glosada', 'pagada', 'cerrada', 'devuelta'].includes(c.claim_status) ? money(c.balance) : '—'}${Number(c.glosado) > 0 ? html`<div class="small" style="color:var(--bad)">Glosado ${money(c.glosado)}</div>` : ''}</td>` : ''}
    </tr>`; })}</tbody></table></div>${pager(res.count, st.page)}`;
  }, { isEmpty: (r) => !r.data.length, empty: () => emptyView('Sin reclamaciones', 'No hay reclamaciones con estos filtros.', can('claims.capture', role) ? html`<a class="btn primary" href="#/captura">Ir a Captura rápida</a>` : '') });

  async function reviewDuplicateDialog(lineA, lineB) {
    const d = [...dupMap.values()].flat().find((x) => x.line_id === lineA && x.other_line_id === lineB)
      || coreDupPairs.find((x) => x.line_id === lineA && x.other_line_id === lineB);
    if (!d) { toast('La coincidencia ya no está disponible. Vuelva a comprobarla.', 'warn'); return; }
    const comparison = await comparisonDetail(lineA, lineB);
    const r = await formDialog({
      title: 'Comparar y revisar coincidencia', submitLabel: 'Guardar decisión', wide: true,
      body: html`<div class="note ${d.blocks_radicacion ? 'bad' : 'warn'}">
        <b>Coincidencias:</b> ${(d.matched_fields || []).join(' · ')}<br>
        <b>Reclamaciones:</b> ${d.folio || d.line_id} ↔ ${d.other_folio || d.other_line_id}<br>
        <b>Paciente:</b> ${d.patient_name} · NSS ${d.member_number}<br>
        <b>Próximo paso:</b> ${d.review_decision === 'duplicado_confirmado' ? 'Gestiona la reclamación correspondiente. Guardar la revisión no excluye ni corrige ninguna reclamación.' : 'Compara ambas fichas y verifica los datos antes de registrar una decisión. La exclusión requiere una gestión separada.'}
      </div>
      ${comparison}
      <p class="small muted">Guardar registra la decisión. No elimina, anula ni corrige automáticamente ninguna reclamación.</p>
      <div class="form-grid">
        <div class="field"><label for="dup_dec">Decisión *</label><select id="dup_dec" name="decision">
          <option value="">Seleccione…</option>
          <option value="ambas_validas">Ambas reclamaciones son válidas</option>
          <option value="duplicado_confirmado">Duplicado confirmado</option>
          <option value="dato_corregido">Dato ya corregido en la reclamación</option>
          <option value="no_duplicado">No es duplicado</option>
        </select></div>
        <div class="field" style="grid-column:1/-1"><label for="dup_reason">Justificación *</label><textarea id="dup_reason" name="reason" rows="3" maxlength="500" placeholder="Explique por qué se conserva, corrige o descarta la coincidencia."></textarea></div>
      </div>`,
      onOpen: (form, dialog) => {
        bindComparisonFilter(form);
        form.elements.decision.value = d.review_decision || '';
        form.addEventListener('click', (e) => { if (e.target.closest('a[href]')) dialog.close(); });
      },
      onSubmit: async (data, form) => {
        if (!data.decision) { fieldError(form.elements.decision, 'Seleccione una decisión.'); return false; }
        if (String(data.reason || '').trim().length < 5) { fieldError(form.elements.reason, 'Escriba una justificación de al menos 5 caracteres.'); return false; }
        await reviewClaimDuplicate(lineA, lineB, data.decision, data.reason.trim());
        return true;
      }
    });
    // 5.48.1 · El toast confirma antes del reload: el usuario sabe que la decisión quedó
    // registrada sin esperar a que `loadCoreDuplicates()` termine (puede traer hasta 1000
    // reclamaciones). El reload pasa a fire-and-forget con `.catch` a toast. Mantiene el
    // comportamiento del rediseño de #178 pero elimina la latencia visible entre el click
    // en «Guardar decisión» y el feedback del usuario. Alineado con el fix original de #176.
    if (r) {
      toast('Decisión registrada. Consulta el bloqueo actualizado; la revisión no modifica las reclamaciones.', 'warn');
      loadCoreDuplicates().catch((e) => toast(friendlyError(e), 'warn'));
      load();
    }
  }

  $('#coreDup', main).addEventListener('click', (e) => {
    if (e.target.closest('[data-retry-duplicates]')) { loadCoreDuplicates(); return; }
    const resolveButton = e.target.closest('[data-core-resolve]');
    if (resolveButton) {
      const d = coreDupPairs.find((x) => resolutionKey(x.line_id, x.other_line_id) === resolutionKey(resolveButton.dataset.coreResolve, resolveButton.dataset.coreOther));
      if (!d) { toast('La coincidencia ya no está disponible. Vuelve a comprobar.', 'warn'); return; }
      busy(resolveButton, async () => {
        const { resolveDuplicateDialog } = await import('./duplicate-resolution.js');
        const result = await resolveDuplicateDialog(d, { role, viewAs: ctx.viewAs, onRefresh: async () => { if (!(await loadCoreDuplicates())) throw new Error('No se pudieron comprobar las coincidencias. Vuelve a intentar.'); await load(); } });
        if (result?.status === 'pendiente') { pendingResolutionPairs.add(resolutionKey(d.line_id, d.other_line_id)); drawCoreDuplicates(); }
      }).catch((err) => toast(friendlyError(err), 'bad'));
      return;
    }
    const button = e.target.closest('[data-core-review]');
    if (!button) return;
    // No envolvemos en busy() el botón externo: el diálogo tiene su propio estado
    // ocupado en el botón «Guardar decisión» y el externo se repinta cuando el
    // reload termina, así que marcarlo «Procesando…» durante toda la sesión del
    // diálogo (incluyendo lo que el usuario tardó en decidir) era engañoso.
    reviewDuplicateDialog(button.dataset.coreReview, button.dataset.coreOther)
      .catch((err) => toast(friendlyError(err), 'bad'));
  });

  // ------------------------------------------------------------ eventos
  const selectGroup = (e) => {
    const b = e.target.closest('button[data-g]');
    if (!b) return;
    st.group = b.dataset.g; st.status = ''; $('#fs', main).value = ''; st.page = 0;
    sel.clear(); drawBulk(); drawTabs(); drawFunnel(); load();
  };
  ['#tabs', '#k', '#funnel'].forEach((selector) => $(selector, main).addEventListener('click', selectGroup));
  // 5.70.0 · debounceSearch no notifica para refrescar chips → se engancha también por input directo
  debounceSearch($('#q', main), st, () => { drawActiveFilters(); load(); });
  $('#fr', main)?.addEventListener('change', (e) => {
    st.submissionId = e.target.value; st.page = 0; sel.clear();
    if (st.submissionId) { st.group = 'todas'; st.status = ''; $('#fs', main).value = ''; }
    drawLot(); drawBulk(); drawTabs(); drawFunnel(); drawActiveFilters(); load();
  });
  [['#fx', 'dossier'], ['#fs', 'status'], ['#fl', 'location'], ['#fp', 'providerId'], ['#fa', 'arsId'], ['#ff', 'from'], ['#ft', 'to']].forEach(([s, k]) =>
    $(s, main).addEventListener('change', (e) => { st[k] = e.target.value; st.page = 0; if (k === 'status') drawTabs(); drawActiveFilters(); load(); }));
  // 5.70.0 · Click en un chip (×) o en "Limpiar todo"
  $('#activeFilters', main).addEventListener('click', (e) => {
    if (e.target.id === 'clearAllFilters') { clearAllFilters(); return; }
    const x = e.target.closest('[data-clear-filter]');
    if (x) clearFilter(x.dataset.clearFilter);
  });
  list.addEventListener('change', (e) => {
    if (e.target.id === 'all') { $$('[data-sel]', list).forEach((c) => { c.checked = e.target.checked; if (c.checked) sel.add(c.dataset.sel); else sel.delete(c.dataset.sel); }); drawBulk(); return; }
    const c = e.target.closest('[data-sel]'); if (c) { if (c.checked) sel.add(c.dataset.sel); else sel.delete(c.dataset.sel); drawBulk(); }
  });
  list.addEventListener('click', (e) => {
    const p = e.target.closest('[data-page]'); if (p) { st.page = Number(p.dataset.page); load(); return; }
    const dup = e.target.closest('[data-review-dup]');
    if (dup) { reviewDuplicateDialog(dup.dataset.reviewDup, dup.dataset.other).catch((err) => toast(friendlyError(err), 'bad')); return; }
    if (e.target.closest('input,a,label,button')) return;
    const row = e.target.closest('tr[data-id]'); if (row) location.hash = `#/reclamaciones/${row.dataset.id}`;
  });
  $('#bulk', main).addEventListener('click', async (e) => {
    const b = e.target.closest('button'); if (!b) return;
    if (b.dataset.clear != null) { sel.clear(); $$('[data-sel]', list).forEach((c) => { c.checked = false; }); drawBulk(); return; }
    if (b.dataset.merge != null) {
      try {
        const picked = mergeable(rows.filter((r) => sel.has(r.id)));
        if (!picked) return;
        const [target, ...others] = picked;
        const res = await formDialog({
          title: 'Unir en una radicación', submitLabel: `Unir en ${target.folio}`,
          body: html`<div class="note warn">Se mueven <b>todas</b> las reclamaciones de ${others.map((l) => `${l.folio} (${l.lines})`).join(', ')} a <b>${target.folio}</b> (${target.lines}).
            Quedará una sola radicación de ${num(picked.reduce((n, l) => n + Number(l.lines), 0))} reclamaciones por ${money(picked.reduce((n, l) => n + Number(l.claimed), 0))}. Esto no se deshace desde la pantalla.</div>
            <p>Confirma antes que la ARS acepta varios meses en una sola factura.</p>
            <div class="field"><label for="merge-reason">Motivo (mínimo 10 caracteres)</label><textarea id="merge-reason" name="reason" rows="3" maxlength="300" required></textarea></div>`,
          onSubmit: (d) => mergeSubmissions(target.id, others.map((l) => l.id), d.reason)
        });
        if (res) { toast(`${res.folio}: ${num(res.lines)} reclamaciones en una sola radicación`, 'ok'); location.hash = `#/radicaciones/${target.id}`; }
      } catch (err) { toast(friendlyError(err), 'bad'); }
      return;
    }
    const { moveDialog, auditDialog } = await import('./claim-dialogs.js');
    try {
      if (b.dataset.bulk) {
        const done = await moveDialog([...sel], b.dataset.bulk, { role, transitions, locations, count: sel.size });
        if (done != null) { toast(`${num(done)} reclamaciones actualizadas`, 'ok'); sel.clear(); load(); }
      } else if (b.dataset.rs != null) {
        const { resubmitDialog } = await import('./claim-dialogs.js');
        const chosen = rows.filter((r) => sel.has(r.id));
        const sub = await resubmitDialog(chosen.map((r) => r.id), chosen[0]?.submission_folio);
        if (sub) { toast('Radicación complementaria creada', 'ok'); location.hash = `#/radicaciones/${sub}`; }
      } else if (b.dataset.dx != null) {
        const { exceptionDialog } = await import('./dossier-card.js');
        const n = await exceptionDialog(rows.filter((r) => sel.has(r.id) && !r.dossier_ok).map((r) => r.id));
        if (n != null) { toast(`Excepción registrada en ${num(n)} reclamaciones`, 'ok'); sel.clear(); load(); }
      } else if (b.dataset.audit != null) {
        const done = await auditDialog([...sel]);
        if (done != null) { toast(`${num(done)} reclamaciones auditadas`, 'ok'); sel.clear(); load(); }
      }
    } catch (err) { toast(friendlyError(err), 'bad'); }
  });
  $('#csv', main).addEventListener('click', (e) => busy(e.currentTarget, async () => {
    const all = []; let page = 0;
    for (;;) { const r = await listClaims({ ...st, page, size: 1000, realOnly: staff }); all.push(...r.data); if (r.data.length < 1000 || all.length >= 20000) break; page += 1; }
    const head = ['Folio', 'Fecha servicio', 'Médico', 'ARS', 'Radicación', 'Paciente', 'NSS', 'Autorización', 'Servicio', 'SIMON', 'CUPS', 'Tarifa contractual', 'Reclamado', 'Expediente', 'Estado', 'Avance %', 'Ubicación', 'Responsable', 'Próximo paso'];
    if (money_) head.push('Pagado', 'Glosado', 'Saldo');
    downloadCsv(`reclamaciones_${todayISO()}.csv`, head, all.map((c) => {
      const r = [c.folio, c.service_date, c.provider_name, c.ars_name, c.submission_folio, c.patient_name, c.member_number, c.authorization_number, c.service_name, c.simon, c.cups,
        c.tariff_amount, c.claimed, c.dossier_ok ? (c.dossier_missing ? 'Con excepción' : 'Completo') : `Faltan ${c.dossier_missing}`, claimStatus(c.claim_status)[0], c.avance ?? 0, c.location_name, c.custodian_name, c.next_step];
      if (money_) r.push(c.paid, c.glosado, c.balance);
      return r;
    }));
  }));
  load();
}
