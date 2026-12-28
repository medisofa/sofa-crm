/** SOFA · Glosas: bandeja con plazos, Pareto de motivos, tasa por ARS y ficha de cada glosa */
import { html, render as paint, $, debounceSearch } from '../utils/dom.js';
import { loadInto, emptyView, errorView, loadingView, toast, friendlyError, opt, busy } from '../utils/ui.js';
import { listGlosas, glosaSummary, glosaPareto, arsReconciliation, getGlosa, glosaItems, glosaAppeals, glosaHistory, changeGlosaStatus, GLOSA_OPEN, conciliationActs, glosaAiAnalyze, glosaCauseCatalog, saveGlosaCause } from '../services/finance.js';
import { profileNames } from '../services/submissions.js';
import { listArs } from '../services/catalog.js';
import { money, num, date, dateTime, period, todayISO } from '../utils/formatters.js';
import { glosaStatus, AUDIT_TYPES, ACT_RESULT } from '../utils/constants.js';
import { can, isStaff } from '../utils/permissions.js';
import { CONFIG } from '../config.js';
import { pager } from '../utils/pager.js';

const pct = (a, b) => (Number(b) > 0 ? Math.round((1000 * Number(a)) / Number(b)) / 10 : 0);
const bar = (v, max, color = 'var(--navy-2)') => html`<div style="height:8px;background:var(--surface-2);border-radius:4px;overflow:hidden;margin-top:4px"><div style="height:100%;width:${max ? Math.max(2, Math.round((100 * v) / max)) : 0}%;background:${color}"></div></div>`;
/** Score heurístico de prioridad para glosas abiertas: urgencia del plazo + monto. */
const glosaRisk = (g) => {
  if (!GLOSA_OPEN.includes(g.status) || !hasDeadline(g)) return null;
  const dl = Number(g.days_left), amt = Number(g.amount);
  if (dl < 0) return ['Vencida', 'bad'];
  if (dl <= 3) return ['Urgente', 'bad'];
  if (dl <= 7 && amt > 30000) return ['Urgente', 'bad'];
  if (dl <= 7) return ['Urgente', 'warn'];
  if (dl <= 15 && amt > 50000) return ['Revisar', 'warn'];
  return null;
};

const hasDeadline = g => g.days_left != null && g.days_left !== '' && Number.isFinite(Number(g.days_left));
const deadlineLabel = g => {
  if (!hasDeadline(g)) return 'Sin plazo';
  const days = Number(g.days_left);
  if (days < 0) return 'Vencida';
  return days === 0 ? 'Vence hoy' : days === 1 ? 'Vence mañana' : `En ${days} días`;
};

function mobileGlosa(g, staff) {
  const [label, color] = glosaStatus(g.status);
  const open = GLOSA_OPEN.includes(g.status);
  const risk = glosaRisk(g);
  return html`<details>
    <summary>
      <div class="gl-line"><small>${g.glosa_folio || g.folio} · ${g.ars_name}</small>
        <span class="pill ${open ? risk?.[1] || '' : color}">${open ? deadlineLabel(g) : label}</span></div>
      <div class="gl-reason">${g.main_reason || 'Sin motivo registrado'}</div>
      <div class="gl-line"><div><small>${open ? 'En disputa' : 'Glosado'} </small><b>${money(open ? g.in_dispute : g.amount)}</b></div>
        <span class="gl-more">Detalle</span></div>
    </summary>
    <div class="gl-extra">
      <div>${g.provider_name}${staff && g.client_name ? ` · ${g.client_name}` : ''}</div>
      <div>${g.folio} · ${label}</div>
      <div>Glosado · ${money(g.amount)}</div>
      ${open ? html`<div>Fecha límite · ${date(g.appeal_deadline)}</div>` : ''}
      <a class="btn" href="#/glosas/${g.id}">Abrir ficha</a>
    </div>
  </details>`;
}

export async function render(main, ctx) {
  if (ctx.arg) return renderDetail(main, ctx);
  const staff = isStaff(ctx.role);
  const st = { group: 'abiertas', arsId: '', q: '', page: 0 };
  paint(main, html`
    <div class="gl-board"><div class="page-head"><div class="t"><h2>Glosas<span class="gl-mobile-title"> y recuperación</span></h2><p>Cada glosa se trabaja dos veces: se apela para recuperar el dinero y se corrige la causa para que no se repita.</p></div></div>
    <div class="grid kpis" id="k"></div>
    <div class="grid two gl-analysis" style="margin-top:14px"><div class="card"><h2>Principales motivos</h2><p class="sub">Monto glosado por motivo (Pareto).</p><div id="par"></div></div>
      <div class="card"><h2>Tasa de glosa por ARS</h2><p class="sub">Glosado sobre lo radicado.</p><div id="rate"></div></div></div>
    <div class="tabs" id="tabs" role="group" aria-label="Estado" style="margin-top:14px"></div>
    <div class="toolbar"><label class="sr-only" for="q">Buscar</label><input class="input grow" id="q" type="search" placeholder="Folio, prestador, cliente o referencia ARS">
      <label class="sr-only" for="ars">ARS</label><select class="input" id="ars" style="width:auto"><option value="">Todas las ARS</option></select></div>
    <div class="gl-local">
      <label for="gl-order">En esta página</label>
      <select class="input" id="gl-order"><option value="deadline">Fecha límite</option><option value="amount">Mayor glosado</option></select>
      <button type="button" class="btn" id="gl-soon" aria-pressed="false" title="Abiertas con plazo de 0 a 15 días">≤ 15 días</button>
    </div>
    <div id="l"></div></div>
    ${can('glosas.edit', ctx.role) ? html`<div class="card" style="margin-top:14px"><h2>Banco de respuestas</h2><p class="sub">Respuestas por motivo y ARS para apelar más rápido. La tasa de éxito es lo recuperado sobre lo glosado en las glosas ya resueltas que usaron cada respuesta.</p><div id="bank"></div></div>
    <div class="card" style="margin-top:14px"><h2>Catálogo de causas (agente IA)</h2><p class="sub">Causa probable, acciones recomendadas y tip de prevención por motivo. Lo consume el análisis automático de cada glosa.</p><div id="causas"></div></div>` : ''}`);
  if ($('#bank', main)) drawBank($('#bank', main));
  if ($('#causas', main)) drawCauseCatalog($('#causas', main));
  const tabs = [['abiertas', 'Abiertas'], ['resueltas', 'Resueltas'], ['todas', 'Todas']];
  const drawTabs = () => paint($('#tabs', main), html`${tabs.map(([k, l]) => html`<button data-g="${k}" aria-pressed="${st.group === k}">${l}</button>`)}`);
  drawTabs();
  listArs().then((a) => paint($('#ars', main), html`<option value="">Todas las ARS</option>${a.map((x) => opt(x.id, x.name))}`)).catch(() => { toast('No se pudieron cargar las ARS', 'warn'); });

  // Un fallo de conciliación no debe bloquear el resumen ni los motivos.
  const options = { realOnly: staff };
  let pareto;
  function getReasons() {
    return pareto ??= glosaPareto(options).then((rows) => {
      if (rows.some((r) => !hasAmount(r.amount))) throw new Error('Hay glosas sin importe confirmado.');
      return rows;
    }).catch((error) => { pareto = null; throw error; });
  }
  function hasAmount(value) {
    return (typeof value === 'number' || (typeof value === 'string' && value.trim() !== '')) && Number.isFinite(Number(value));
  }
  loadInto($('#k', main), () => glosaSummary(options), (k) => {
    const recov = Number(k.total_recovered), acc = Number(k.total_accepted);
    const resolved = recov + acc;
    const valid = hasAmount(k.total_recovered) && hasAmount(k.total_accepted) && Number.isFinite(resolved) && recov >= 0 && acc >= 0;
    const rate = valid && resolved > 0 ? pct(recov, resolved) : null;
    return html`
      <div class="gl-metrics">
        <div class="gl-pair"><div><small>En disputa</small><strong>${money(k.total_in_dispute)}</strong></div>
          <div><small>Recuperado</small><strong>${money(k.total_recovered)}</strong></div></div>
        ${rate === null ? html`<div class="small muted">${valid ? 'Sin montos resueltos' : 'Porcentaje no disponible'}</div>`
          : html`<progress aria-label="Porcentaje recuperado" value="${rate}" max="100"></progress>
            <small>${rate}% recuperado de ${money(resolved)} resueltos</small>`}
        <details><summary>Totales generales · ${num(k.total_count)} glosas</summary>
          <div>Glosado · ${money(k.total_amount)}</div>
          <div>Hasta 7 días, incluidas vencidas · ${num(k.soon_count)}</div>
          <div>De 0 a 15 días · ${num(k.sla15_count)} · ${money(k.sla15_amount)}</div>
        </details>
      </div>
      <div class="kpi gl-desktop-kpi"><div class="l">Glosado</div><div class="v">${money(k.total_amount)}</div><div class="h">${num(k.total_count)} glosas</div></div>
      <div class="kpi gl-desktop-kpi"><div class="l">En disputa</div><div class="v">${money(k.total_in_dispute)}</div></div>
      <div class="kpi gl-desktop-kpi"><div class="l">Recuperado</div><div class="v" style="color:var(--ok)">${money(k.total_recovered)}</div><div class="h">${rate === null ? 'Sin tasa disponible' : `${rate}% de lo resuelto`}</div></div>
      <div class="kpi gl-desktop-kpi"><div class="l">Vencen en 7 días o menos</div><div class="v" style="${k.soon_count ? 'color:var(--bad)' : ''}">${num(k.soon_count)}</div><div class="h">Incluye las vencidas</div></div>
      <div class="kpi gl-desktop-kpi" title="Glosas abiertas que deben responderse en los próximos 15 días (SLA interno SOFA)"><div class="l">SLA ≤ 15 días</div><div class="v" style="${k.sla15_count > 5 ? 'color:var(--warn)' : ''}">${num(k.sla15_count)}</div><div class="h">${money(k.sla15_amount)}</div></div>`;
  });
  loadInto($('#par', main), getReasons, (par) => {
    const byReason = {}; par.forEach((p) => { byReason[p.reason_name] = (byReason[p.reason_name] || 0) + Number(p.amount); });
    const reasons = Object.entries(byReason).sort((a, b) => b[1] - a[1]).slice(0, 8); const maxR = reasons[0]?.[1] || 0;
    return reasons.length ? html`${reasons.map(([n, v]) => html`<div style="margin:8px 0"><div class="small" style="display:flex;justify-content:space-between"><span>${n}</span><b>${money(v)}</b></div>${bar(v, maxR, 'var(--red)')}</div>`)}` : html`<p class="small muted">Aún no hay glosas.</p>`;
  }, { isEmpty: () => false });

  const rateBox = $('#rate', main);
  async function loadRates() {
    paint(rateBox, loadingView(3));
    try {
      const [par, rec] = await Promise.all([getReasons(), arsReconciliation(options)]);
      paint(rateBox, rateView(par, rec));
    } catch {
      paint(rateBox, html`<div class="note" role="status">Tasa por ARS no disponible. No se pudieron verificar los importes. <button type="button" class="btn sm">Reintentar</button></div>`);
      $('button', rateBox).addEventListener('click', loadRates);
    }
  }
  loadRates();
  function rateView(par, rec) {
    const byArs = {}; par.forEach((p) => { byArs[p.ars_id] = byArs[p.ars_id] || { name: p.ars_name, g: 0 }; byArs[p.ars_id].g += Number(p.amount); });
    const radByArs = {};
    for (const r of rec) {
      // Un importe ausente invalida la base completa de esa ARS.
      radByArs[r.ars_id] = hasAmount(r.radicado) ? (radByArs[r.ars_id] ?? 0) + Number(r.radicado) : NaN;
    }
    const rates = Object.entries(byArs).map(([id, x]) => [x.name, radByArs[id] > 0 ? pct(x.g, radByArs[id]) : null, x.g]).sort((a, b) => b[1] - a[1]);
    return rates.length ? html`${rates.map(([n, r, g]) => html`<div style="margin:8px 0"><div class="small" style="display:flex;justify-content:space-between"><span>${n}</span><b>${r == null ? 'Sin base' : `${r}%`} · ${money(g)}</b></div>${r == null ? '' : bar(r, Math.max(...rates.map((x) => x[1])), r > 5 ? 'var(--red)' : 'var(--navy-2)')}</div>`)}<p class="small muted">Meta de SOFA: menos de 5%.</p>` : html`<p class="small muted">Sin datos.</p>`;
  }

  const list = $('#l', main);
  const order = $('#gl-order', main);
  const soon = $('#gl-soon', main);
  let rows = [];
  function drawCards() {
    const cards = $('.gl-cards', list);
    if (!cards) return;
    const filtered = soon.getAttribute('aria-pressed') === 'true';
    const visible = filtered ? rows.filter(g => GLOSA_OPEN.includes(g.status) && hasDeadline(g)
      && Number(g.days_left) >= 0 && Number(g.days_left) <= 15) : [...rows];
    if (order.value === 'amount') visible.sort((a, b) => Number(b.amount) - Number(a.amount));
    paint(cards, visible.length ? html`${visible.map(g => mobileGlosa(g, staff))}`
      : html`<p class="note">No hay glosas con este plazo en la página actual.</p>`);
  }
  order.addEventListener('change', drawCards);
  soon.addEventListener('click', () => {
    soon.setAttribute('aria-pressed', String(soon.getAttribute('aria-pressed') !== 'true'));
    drawCards();
  });
  // La lista de escritorio conserva el orden y la paginación originales del servicio.
  const mobile = window.matchMedia('(max-width:700px)');
  const search = $('#q', main);
  const fullHint = search.placeholder;
  search.title = fullHint;
  const observer = new ResizeObserver(() => {
    if (!list.isConnected) { observer.disconnect(); return; }
    search.placeholder = mobile.matches ? 'Buscar glosa' : fullHint;
    const cards = $('.gl-cards', list);
    if (!cards) return;
    if (!mobile.matches) cards.replaceChildren();
    else if (!cards.childElementCount) drawCards();
  });
  observer.observe(list);
  const load = async () => {
    const target = document.createElement('div');
    list.replaceChildren(target);
    const request = { ...st, size: CONFIG.PAGE_SIZE, realOnly: staff };
    await loadInto(target, async () => {
      const result = await listGlosas(request);
      if (list.contains(target)) rows = result.data;
      return result;
    }, ({ data, count }) => html`
    <div class="gl-cards" aria-live="polite"></div>
    <div class="table-wrap gl-table"><table class="t cards"><thead><tr><th>Glosa · radicación</th><th>Prestador</th><th>ARS</th><th>Motivo principal</th><th class="n">Glosado</th><th class="n">En disputa</th><th>Estado</th><th>Responder antes de</th><th title="Score de prioridad: urgencia del plazo + monto (SLA interno SOFA)">Prioridad</th></tr></thead>
    <tbody>${data.map((g) => { const [l, c] = glosaStatus(g.status); const open = GLOSA_OPEN.includes(g.status); const risk = glosaRisk(g); return html`<tr data-id="${g.id}" style="cursor:pointer">
      <td data-l="Radicación"><a href="#/glosas/${g.id}" class="mono"><b>${g.glosa_folio || g.folio}</b></a>${g.glosa_folio ? html`<div class="small mono">${g.folio}</div>` : ''}<div class="small muted">${period(g.period)}${g.ars_reference ? ` · ${g.ars_reference}` : ''}</div></td>
      <td data-l="Prestador" title="${g.provider_name}">${g.provider_name}${isStaff(ctx.role) ? html`<div class="small muted">${g.client_name}</div>` : ''}</td>
      <td data-l="ARS" title="${g.ars_name}">${g.ars_name}</td><td data-l="Motivo" title="${g.main_reason || ''}">${g.main_reason || '—'}${g.items > 1 ? html` <span class="small muted">(${g.items} servicios)</span>` : ''}</td>
      <td data-l="Glosado" class="n">${money(g.amount)}</td><td data-l="En disputa" class="n">${money(g.in_dispute)}</td>
      <td data-l="Estado"><span class="pill ${c}" title="${l} · ${g.status}">${l}</span></td>
      <td data-l="Plazo">${open ? html`${date(g.appeal_deadline)}<div class="small" style="${g.days_left < 0 ? 'color:var(--bad);font-weight:600' : g.days_left <= 7 ? 'color:var(--warn);font-weight:600' : ''}">${deadlineLabel(g)}</div>` : '—'}</td>
      <td data-l="Prioridad">${risk ? html`<span class="pill ${risk[1]}">${risk[0]}</span>` : ''}</td></tr>`; })}</tbody></table></div>${pager(count, st.page)}`,
  { isEmpty: (r) => !r.data.length, empty: () => emptyView(st.group === 'abiertas' ? 'Sin glosas abiertas' : 'Sin glosas', 'Las glosas se registran desde la ficha de una radicación ya radicada.', html`<a class="btn" href="#/radicaciones">Ir a radicaciones</a>`) });
    if (!list.contains(target)) return;
    if (mobile.matches) drawCards();
  };
  $('#tabs', main).addEventListener('click', (e) => { const b = e.target.closest('[data-g]'); if (b) { st.group = b.dataset.g; st.page = 0;
    soon.disabled = st.group === 'resueltas';
    if (soon.disabled) soon.setAttribute('aria-pressed', 'false');
    drawTabs(); load(); } });
  debounceSearch($('#q', main), st, load);
  $('#ars', main).addEventListener('change', (e) => { st.arsId = e.target.value; st.page = 0; load(); });
  list.addEventListener('click', (e) => {
    const p = e.target.closest('[data-page]'); if (p) { st.page = Number(p.dataset.page); load(); return; }
    const row = e.target.closest('tr[data-id]'); if (row && !e.target.closest('a')) location.hash = `#/glosas/${row.dataset.id}`;
  });
  load();
}

async function renderDetail(main, ctx) {
  const id = ctx.arg;
  paint(main, html`<div id="g">${loadingView(6)}</div>`);
  const box = $('#g', main);
  const refresh = async () => {
    try {
      const g = await getGlosa(id);
      if (!g) { paint(box, emptyView('Glosa no encontrada', 'No existe o tu rol no tiene acceso.', html`<a class="btn" href="#/glosas">Volver</a>`)); return; }
      const [items, appeals, hist, actas] = await Promise.all([glosaItems(id), glosaAppeals(id), glosaHistory(id), conciliationActs(id).catch(() => [])]);
      const names = await profileNames([...hist.map((h) => h.changed_by), ...appeals.map((a) => a.created_by)]).catch(() => ({}));
      draw(g, items, appeals, hist, names, actas);
    } catch (err) { paint(box, errorView(err)); }
  };
  const draw = (g, items, appeals, hist, names, actas = []) => {
    ctx.setTitle(`${g.glosa_folio || 'Glosa'} · ${g.folio}`);
    const [l, c] = glosaStatus(g.status); const edit = can('glosas.edit', ctx.role); const open = GLOSA_OPEN.includes(g.status);
    const acts = [];
    if (edit && g.status === 'pendiente') acts.push(['analizada', 'Marcar analizada', '']);
    if (edit && open) acts.push(['__appeal', g.appeals ? 'Registrar otra apelación' : 'Apelar', 'primary']);
    if (edit && g.status === 'apelada') acts.push(['en_revision', 'En revisión por la ARS', '']);
    // 1.7 · B3 normativa de auditoría médica
    if (edit && open) acts.push(['__auditor', g.auditor_code ? 'Auditor de la ARS' : 'Registrar auditor de la ARS', '']);
    if (edit && ['apelada', 'en_revision'].includes(g.status)) acts.push(['__concil', 'Solicitar conciliación', '']);
    if (edit && g.status === 'en_conciliacion') acts.push(['__acta', 'Registrar acta', 'primary']);
    if (edit && g.status === 'en_conciliacion' && actas.some((a) => a.result === 'sin_acuerdo')) acts.push(['__arb', 'Pasar a arbitraje', 'danger']);
    if (edit && open && g.status !== 'en_conciliacion') acts.push(['__resolve', g.status === 'en_arbitraje' ? 'Registrar laudo' : 'Registrar resultado', 'primary']);
    if (edit && ['pendiente', 'analizada'].includes(g.status)) acts.push(['aceptada', 'Aceptar sin apelar', 'danger']);
    if (edit && ['aceptada', 'revertida', 'parcial'].includes(g.status)) acts.push(['cerrada', 'Cerrar', '']);
    paint(box, html`
      <div class="page-head"><div class="t"><p><a href="#/glosas">← Glosas</a></p>
        <h2>${g.glosa_folio ? html`<span class="mono">${g.glosa_folio}</span> · ` : 'Glosa · '}<a href="#/radicaciones/${g.submission_id}" class="mono">${g.folio}</a> <span class="pill ${c}">${l}</span></h2>
        <p>${isStaff(ctx.role) ? `${g.client_name} · ` : ''}${g.provider_name} · ${g.ars_name} · ${period(g.period)}${g.ars_reference ? ` · Ref. ARS ${g.ars_reference}` : ''}</p></div>
        <div class="toolbar" style="margin:0">${acts.map(([k, lb, cl]) => html`<button class="btn ${cl}" data-act="${k}">${lb}</button>`)}</div></div>
      ${open ? html`<div class="note ${g.days_left < 0 ? 'bad' : g.days_left <= 7 ? 'warn' : ''}">Notificada el ${date(g.notified_on)}. Responder antes del <b>${date(g.appeal_deadline)}</b> (${g.days_left < 0 ? `vencida hace ${-g.days_left} días` : `faltan ${g.days_left} días`}).</div>` : ''}
      ${g.auditor_code || g.ars_response_due || ['en_conciliacion', 'en_arbitraje'].includes(g.status) || actas.length ? html`<div class="card" style="margin-bottom:14px"><h2>Normativa de auditoría médica</h2>
        <dl class="kv"><dt>Auditor de la ARS</dt><dd>${g.auditor_code ? `${g.auditor_name} · registro ${g.auditor_code} · ${AUDIT_TYPES[g.audit_type] || ''}` : html`<span class="muted">sin registrar (obligatorio para conciliar)</span>`}</dd>
          ${g.ars_response_due ? html`<dt>Respuesta de la ARS</dt><dd>${['apelada', 'en_revision'].includes(g.status) && g.ars_response_due < todayISO() ? html`<b style="color:var(--bad)">vencida el ${date(g.ars_response_due)}: solicitar conciliación</b>` : `hasta el ${date(g.ars_response_due)}`}</dd>` : ''}
          ${g.conciliation_due ? html`<dt>Conciliación</dt><dd>${g.status === 'en_conciliacion' ? `registrar el acta antes del ${date(g.conciliation_due)}` : `plazo ${date(g.conciliation_due)}`}</dd>` : ''}
          ${g.arbitration_reference ? html`<dt>Arbitraje SISALRIL</dt><dd>${g.arbitration_reference} · solicitado el ${date(g.arbitration_filed_on)} · seguimiento ${date(g.arbitration_due)}</dd>` : ''}</dl>
        ${actas.length ? html`<div class="list">${actas.map((a) => html`<div class="li"><div class="b"><div class="t1"><span class="mono">${a.folio}</span> · ${date(a.held_on)} · <span class="pill ${ACT_RESULT[a.result][1]}">${ACT_RESULT[a.result][0]}</span></div>
          <div class="t2">${a.ars_representative} (ARS) · ${a.sofa_representative} (SOFA) · recuperado ${money(a.recovered_total)}</div></div><button class="btn sm" data-acta-pdf="${a.id}">PDF del acta</button></div>`)}</div>` : ''}</div>` : ''}
      <div class="grid kpis"><div class="kpi"><div class="l">Glosado</div><div class="v">${money(g.amount)}</div><div class="h">${num(g.items)} servicios</div></div>
        <div class="kpi"><div class="l">En disputa</div><div class="v">${money(g.in_dispute)}</div></div>
        <div class="kpi"><div class="l">Recuperado</div><div class="v" style="color:var(--ok)">${money(g.recovered)}</div></div>
        <div class="kpi"><div class="l">Aceptado (pérdida)</div><div class="v" style="color:var(--bad)">${money(g.accepted)}</div></div></div>
      ${edit ? html`<div class="card" style="margin-top:14px" id="glosa-ai-card"><h2>Análisis automático</h2>
        <p class="sub">Causa probable, acciones recomendadas y plantillas sugeridas basadas en el catálogo del equipo. No reemplaza el juicio humano.</p>
        <div id="glosa-ai-out"><button class="btn" id="glosa-ai-run">Analizar glosa</button></div></div>` : ''}
      <div class="card" style="margin-top:14px"><h2>Servicios glosados</h2>
        <div class="table-wrap"><table class="t cards"><thead><tr><th>Servicio</th><th>Motivo</th><th class="n">Glosado</th><th class="n">Recuperado</th><th class="n">Aceptado</th></tr></thead><tbody>
        ${items.map((i) => html`<tr><td data-l="Servicio">${i.service_lines?.patient_name}<div class="small muted">${date(i.service_lines?.service_date)} · ${i.service_lines?.procedures?.description}</div></td>
          <td data-l="Motivo">${i.glosa_reasons?.name}<div class="small muted">${i.glosa_reasons?.category}</div></td><td data-l="Glosado" class="n">${money(i.amount)}</td>
          <td data-l="Recuperado" class="n">${money(i.recovered_amount)}</td><td data-l="Aceptado" class="n">${money(i.accepted_amount)}</td></tr>`)}</tbody></table></div></div>
      <div class="grid two" style="margin-top:14px">
        <div class="card"><h2>Apelaciones</h2>${appeals.length ? html`<div class="list">${appeals.map((a) => html`<div class="li"><div class="b"><div class="t1" style="font-weight:500">${date(a.submitted_on)} · <span class="pill ${a.outcome === 'favorable' ? 'ok' : a.outcome === 'desfavorable' ? 'bad' : a.outcome === 'parcial' ? 'warn' : ''}">${{ pendiente: 'Pendiente', favorable: 'Favorable', parcial: 'Parcial', desfavorable: 'Desfavorable' }[a.outcome]}</span></div><div class="t2" style="white-space:pre-wrap">${a.argument}</div><div class="t2">${names[a.created_by] || ''}</div></div></div>`)}</div>` : html`<p class="small muted">Sin apelaciones.</p>`}</div>
        <div class="card"><h2>Historial</h2><div class="list">${hist.map((h) => html`<div class="li"><div class="b"><div class="t1" style="font-weight:500">${h.from_status ? `${glosaStatus(h.from_status)[0]} → ` : ''}${glosaStatus(h.to_status)[0]}</div><div class="t2">${dateTime(h.changed_at)}${names[h.changed_by] ? ` · ${names[h.changed_by]}` : ''}${h.comment ? ` · ${h.comment}` : ''}</div></div></div>`)}</div></div>
      </div>`);
    box.querySelectorAll('[data-acta-pdf]').forEach((b) => b.addEventListener('click', () => busy(b, async () => {
      try { const { downloadActaPdf } = await import('../utils/pdf-invoice.js'); const st = await import('../services/admin.js').then((m) => m.getPublicSettings()).catch(() => null);
        toast(`Descargado ${await downloadActaPdf({ act: actas.find((a) => a.id === b.dataset.actaPdf), glosa: g, items, normRef: st?.glosa_norm_reference })}`, 'ok'); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    })));
    const aiBtn = box.querySelector('#glosa-ai-run');
    if (aiBtn) aiBtn.addEventListener('click', () => busy(aiBtn, async () => {
      try {
        const data = await glosaAiAnalyze(g.id);
        renderGlosaAi(box.querySelector('#glosa-ai-out'), data);
      } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-act]').forEach((b) => b.addEventListener('click', () => busy(b, async () => {
      try {
        const d = await import('./finance-dialogs.js');
        if (b.dataset.act === '__appeal') { if (!(await d.appealDialog(g, items))) return; toast('Apelación registrada', 'ok'); }
        else if (b.dataset.act === '__auditor') { if (!(await d.auditorDialog(g))) return; toast('Auditor registrado', 'ok'); }
        else if (b.dataset.act === '__concil') { if (!(await d.conciliationDialog(g))) return; toast('Glosa en conciliación', 'ok'); }
        else if (b.dataset.act === '__acta') { const r = await d.actaDialog(g, items); if (!r) return; toast('Acta registrada', 'ok'); }
        else if (b.dataset.act === '__arb') { if (!(await d.arbitrationDialog(g))) return; toast('Glosa en arbitraje', 'ok'); }
        else if (b.dataset.act === '__resolve') { const r = await d.resolveDialog(g, items); if (!r) return; toast(`Resultado guardado: ${glosaStatus(r)[0]}`, 'ok'); }
        else { await changeGlosaStatus(g.id, b.dataset.act); toast(`Glosa: ${glosaStatus(b.dataset.act)[0]}`, 'ok'); }
        await refresh();
      } catch (err) { toast(friendlyError(err), 'bad'); }
    })));
  };
  await refresh();
}

/** 1.7 · B3: banco de respuestas con tasa de éxito */
async function drawBank(box) {
  const { glosaTemplates, saveGlosaTemplate, glosaReasons } = await import('../services/finance.js');
  const { listArs } = await import('../services/catalog.js');
  const { formDialog, opt, fieldError } = await import('../utils/ui.js');
  let rows = [];
  const load = () => loadInto(box, async () => { rows = await glosaTemplates(); return rows; }, (list) => html`
    <button class="btn sm primary" id="tpl_new" style="margin-bottom:8px">+ Respuesta</button>
    ${list.length ? html`<div class="table-wrap"><table class="t cards"><thead><tr><th>Motivo</th><th>Respuesta</th><th>ARS</th><th class="n">Usos</th><th class="n">Éxito</th><th></th></tr></thead><tbody>
      ${list.map((t) => html`<tr><td data-l="Motivo">${t.reason_name}</td><td data-l="Respuesta"><b>${t.title}</b>${t.is_active ? '' : html` <span class="pill">Inactiva</span>`}<div class="small muted">${String(t.body).slice(0, 110)}…</div></td>
        <td data-l="ARS">${t.ars_name || 'Todas'}</td><td data-l="Usos" class="n">${num(t.uses)}</td><td data-l="Éxito" class="n">${t.success_rate != null ? html`<b style="color:${t.success_rate >= 60 ? 'var(--ok)' : t.success_rate >= 30 ? 'var(--warn)' : 'var(--bad)'}">${t.success_rate} %</b>` : html`<span class="muted">—</span>`}</td>
        <td data-l=""><button class="btn sm" data-tpl="${t.id}">Editar</button></td></tr>`)}</tbody></table></div>` : html`<p class="small muted">Sin respuestas en el banco.</p>`}`, { isEmpty: () => false });
  box.addEventListener('click', async (e) => {
    const b = e.target.closest('#tpl_new, [data-tpl]'); if (!b) return;
    const t = b.dataset.tpl ? rows.find((x) => x.id === b.dataset.tpl) : {};
    try {
      const [reasons, ars] = await Promise.all([glosaReasons(), listArs().catch(() => [])]);
      const ok = await formDialog({ title: t.id ? 'Editar respuesta' : 'Nueva respuesta del banco', submitLabel: 'Guardar', wide: true,
        body: html`<div class="form-grid"><div class="field"><label for="tp_r">Motivo *</label><select id="tp_r" name="reason">${reasons.map((r) => opt(r.code, r.name, t.reason_code))}</select></div>
          <div class="field"><label for="tp_a">ARS</label><select id="tp_a" name="ars"><option value="">Todas las ARS</option>${ars.map((a) => opt(a.id, a.name, t.ars_id))}</select></div>
          <div class="field" style="grid-column:1/-1"><label for="tp_t">Título *</label><input id="tp_t" name="title" maxlength="100" value="${t.title || ''}"></div></div>
          <div class="field"><label for="tp_b">Texto de la respuesta * <span class="small muted">(usa [CORCHETES] para los datos de cada caso)</span></label><textarea id="tp_b" name="body" rows="6" class="input">${t.body || ''}</textarea></div>
          <label class="check"><input type="checkbox" name="active" ${t.is_active === false ? '' : 'checked'}> Activa</label>`,
        onSubmit: async (d, f) => {
          if ((d.title || '').trim().length < 3) { fieldError(f.elements.title, 'Indique el título'); return false; }
          if ((d.body || '').trim().length < 20) { fieldError(f.elements.body, 'Mínimo 20 caracteres'); return false; }
          return saveGlosaTemplate({ id: t.id, reason: d.reason, ars: d.ars || null, title: d.title.trim(), body: d.body.trim(), active: !!d.active });
        } });
      if (ok) { toast('Respuesta guardada', 'ok'); load(); }
    } catch (err) { toast(friendlyError(err), 'bad'); }
  });
  load();
}

/** 5.35.6 · Pinta el resultado del agente de análisis de glosas. */
function renderGlosaAi(container, data) {
  if (!container) return;
  const items = data?.items || [];
  const actions = data?.top_actions || [];
  const templates = data?.suggested_templates || [];
  const pattern = data?.pattern?.repeated || [];
  const conf = (n) => '★'.repeat(Math.max(0, Math.min(5, Number(n) || 0))) + '☆'.repeat(5 - Math.max(0, Math.min(5, Number(n) || 0)));
  paint(container, html`
    <div class="note info">${data?.summary || ''}</div>
    ${items.length ? html`<h3 style="margin:14px 0 6px">Por motivo</h3>
      <div class="list">${items.map((i) => html`<div class="li" style="align-items:flex-start"><div class="b">
        <div class="t1"><b>${i.reason_name}</b> · ${money(i.amount)} <span class="small muted" title="Confianza del agente">${conf(i.confidence)}</span></div>
        <div class="t2" style="margin-top:4px"><b>Causa probable:</b> ${i.probable_cause}</div>
        ${(i.recommended_actions || []).length ? html`<ul class="small" style="margin:4px 0 0 18px">${(i.recommended_actions || []).map((a) => html`<li>${a}</li>`)}</ul>` : ''}
        ${i.prevention_tip ? html`<div class="small muted" style="margin-top:4px"><b>Prevención:</b> ${i.prevention_tip}</div>` : ''}
      </div></div>`)}</div>` : ''}
    ${actions.length ? html`<h3 style="margin:14px 0 6px">Acciones recomendadas</h3>
      <ol class="small">${actions.map((a) => html`<li>${a}</li>`)}</ol>` : ''}
    ${templates.length ? html`<h3 style="margin:14px 0 6px">Plantillas del banco de respuestas</h3>
      <div class="list">${templates.map((t) => html`<div class="li"><div class="b"><div class="t1"><b>${t.title}</b> ${t.ars_match ? html`<span class="pill ok">ARS exacta</span>` : html`<span class="pill">genérica</span>`}</div>
        <div class="small muted">${t.reason_name}</div><div class="t2 small">${t.body_preview}…</div></div></div>`)}</div>` : ''}
    ${pattern.length ? html`<div class="note warn" style="margin-top:14px"><b>Patrón detectado:</b> en los últimos 90 días esta ARS glosó
      ${pattern.map((p, n) => html`${n ? ', ' : ''}${p.n} veces por «${p.reason_name}» (${money(p.total)})`)}. Revisar el proceso de captura o la configuración contractual.</div>` : ''}
    <p class="small muted" style="margin-top:14px">Agente determinístico (${data?.engine || 'rule-based'}). Las causas y acciones las edita el equipo de glosas.</p>`);
}

/** 5.35.7 · Catálogo de causas por motivo. Lista editable que alimenta al agente IA. */
async function drawCauseCatalog(box) {
  const { formDialog, fieldError } = await import('../utils/ui.js');
  const reload = async () => {
    try {
      const rows = await glosaCauseCatalog();
      if (!rows.length) { paint(box, html`<p class="small muted">No hay motivos activos todavía.</p>`); return; }
      const stars = (n) => '★'.repeat(Math.max(0, Math.min(5, Number(n) || 0))) + '☆'.repeat(5 - Math.max(0, Math.min(5, Number(n) || 0)));
      paint(box, html`<div class="table-wrap"><table class="t cards"><thead><tr>
        <th>Motivo</th><th>Causa probable</th><th>Acciones</th><th>Confianza</th><th></th></tr></thead><tbody>
        ${rows.map((r) => {
          const c = Array.isArray(r.glosa_cause_catalog) ? r.glosa_cause_catalog[0] : r.glosa_cause_catalog;
          return html`<tr>
            <td data-l="Motivo"><b>${r.name}</b><div class="small muted">${r.category || ''}</div></td>
            <td data-l="Causa probable">${c?.probable_cause || html`<span class="small muted">Sin registrar</span>`}</td>
            <td data-l="Acciones">${(c?.recommended_actions || []).length ? html`<ol class="small" style="margin:0 0 0 18px">${(c.recommended_actions).map((a) => html`<li>${a}</li>`)}</ol>` : html`<span class="small muted">—</span>`}</td>
            <td data-l="Confianza" class="small">${c ? stars(c.confidence) : '—'}</td>
            <td data-l=""><button class="btn sm" data-edit-cause="${r.code}">${c ? 'Editar' : 'Agregar'}</button></td></tr>`;
        })}</tbody></table></div>`);
      box.querySelectorAll('[data-edit-cause]').forEach((b) => b.addEventListener('click', async () => {
        const row = rows.find((x) => x.code === b.dataset.editCause);
        const c = Array.isArray(row?.glosa_cause_catalog) ? row.glosa_cause_catalog[0] : row?.glosa_cause_catalog;
        const ok = await causeEditDialog(row, c, formDialog, fieldError);
        if (ok) { toast('Catálogo actualizado', 'ok'); reload(); }
      }));
    } catch (err) { paint(box, html`<div class="note bad">${friendlyError(err)}</div>`); }
  };
  reload();
}

async function causeEditDialog(reason, current, formDialog, fieldError) {
  const actions = (current?.recommended_actions || []).join('\n');
  return formDialog({
    title: `Causa: ${reason.name}`, submitLabel: 'Guardar', wide: true,
    body: html`<p class="small muted">Motivo: <b>${reason.name}</b> (código <span class="mono">${reason.code}</span>, ${reason.category || 'sin categoría'})</p>
      <div class="form-grid">
        <div class="field" style="grid-column:1/-1"><label for="cz_c">Causa probable *</label>
          <textarea id="cz_c" name="probable_cause" rows="2" maxlength="400" required>${current?.probable_cause || ''}</textarea></div>
        <div class="field" style="grid-column:1/-1"><label for="cz_a">Acciones recomendadas (una por línea, máximo 10)</label>
          <textarea id="cz_a" name="actions" rows="6" placeholder="Verificar afiliación en el portal...
Adjuntar captura con fecha y número...">${actions}</textarea></div>
        <div class="field" style="grid-column:1/-1"><label for="cz_p">Tip de prevención (opcional)</label>
          <textarea id="cz_p" name="prevention_tip" rows="2" maxlength="400">${current?.prevention_tip || ''}</textarea></div>
        <div class="field"><label for="cz_conf">Confianza (1–5)</label>
          <input id="cz_conf" name="confidence" type="number" min="1" max="5" step="1" value="${current?.confidence ?? 3}"></div>
      </div>`,
    onSubmit: async (d, f) => {
      if (!d.probable_cause?.trim()) { fieldError(f.elements.probable_cause, 'Escribe la causa probable'); return false; }
      const arr = String(d.actions || '').split('\n').map((s) => s.trim()).filter(Boolean).slice(0, 10);
      const conf = Math.max(1, Math.min(5, Number(d.confidence) || 3));
      return saveGlosaCause({ reason_code: reason.code, probable_cause: d.probable_cause.trim(),
        recommended_actions: arr, prevention_tip: (d.prevention_tip || '').trim() || null, confidence: conf });
    }
  });
}
