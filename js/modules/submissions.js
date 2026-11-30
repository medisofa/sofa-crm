/** SOFA · Radicaciones: listado con filtros y cifras */
import { html, render as paint, $, debounceSearch } from '../utils/dom.js';
import { loadInto, emptyView, toast, friendlyError, opt } from '../utils/ui.js';
import { listSubmissions, submissionSummary, GROUPS } from '../services/submissions.js';
import { listArs } from '../services/catalog.js';
import { money, num, date, period, todayISO } from '../utils/formatters.js';
import { subStatus } from '../utils/constants.js';
import { can, isStaff } from '../utils/permissions.js';
import { CONFIG } from '../config.js';
import { pager } from './clients.js';

const daysTo = (iso) => (iso ? Math.round((new Date(`${iso}T00:00:00`) - new Date(`${todayISO()}T00:00:00`)) / 86400000) : null);

export async function render(main, ctx) {
  if (ctx.arg) { const m = await import('./submission.js'); return m.render(main, ctx); }
  const staff = isStaff(ctx.role);
  const st = { group: staff && ctx.role !== 'auditor' ? 'preparacion' : 'todas', arsId: '', period: '', q: '', page: 0 };
  paint(main, html`
    <div class="page-head"><div class="t"><h2>Radicaciones</h2><p>Desglose de los servicios de cada mes por prestador y ARS, desde la recepción hasta el cobro.</p></div>
      ${can('subs.create', ctx.role) ? html`<button class="btn primary" id="new">+ Nueva radicación</button>` : ''}</div>
    <div class="grid kpis" id="k"></div>
    <div class="tabs" id="tabs" role="group" aria-label="Estado" style="margin-top:14px"></div>
    <div class="toolbar">
      <label class="sr-only" for="q">Buscar</label><input class="input grow" id="q" type="search" placeholder="Folio, prestador o cliente">
      <label class="sr-only" for="ars">ARS</label><select class="input" id="ars" style="width:auto"><option value="">Todas las ARS</option></select>
      <label class="sr-only" for="per">Período</label><input class="input" id="per" type="month" style="width:auto" max="${todayISO().slice(0, 7)}">
    </div>
    <div id="l"></div>`);

  const drawTabs = () => paint($('#tabs', main), html`${Object.entries(GROUPS).map(([k, g]) => html`<button data-g="${k}" aria-pressed="${st.group === k}">${g.label}</button>`)}`);
  drawTabs();
  listArs().then((ars) => paint($('#ars', main), html`<option value="">Todas las ARS</option>${ars.map((a) => opt(a.id, a.name))}`)).catch(() => { toast('No se pudieron cargar las ARS', 'warn'); });

  // Tarjetas
  submissionSummary({ realOnly: staff }).then((k) => {
    paint($('#k', main), html`
      <div class="kpi"><div class="l">En preparación</div><div class="v">${num(k.prep_count)}</div><div class="h">${money(k.prep_claimed)}</div></div>
      <div class="kpi"><div class="l">Listas para radicar</div><div class="v">${num(k.ready_count)}</div><div class="h">${money(k.ready_claimed)}</div></div>
      <div class="kpi"><div class="l">Radicadas por cobrar</div><div class="v">${money(k.open_balance)}</div><div class="h">${num(k.open_count)} radicaciones</div></div>
      <div class="kpi"><div class="l">Plazo de pago vencido</div><div class="v" style="${k.late_count ? 'color:var(--bad)' : ''}">${num(k.late_count)}</div><div class="h">${num(k.soon_count)} vencen en 15 días o menos</div></div>`);
  }).catch((e) => paint($('#k', main), html`<div class="note bad">${friendlyError(e)}</div>`));

  const list = $('#l', main);
  // 5.49 · Tabla rediseñada: cada fila es UN LOTE (no una reclamación).
  //   · ARS prominente (era secundaria y la pill "Sin código" la tapaba).
  //   · "Reclamaciones" = conteo real de líneas del lote (antes "Servicios" con "—").
  //   · Factura = NCF + fecha de emisión (antes no estaba en la lista).
  //   · Recibido = fecha en que la ARS recibió el lote + nº de acuse (antes solo
  //     estaba en un subtexto del estado).
  //   · Se quita "Expediente" (docs_pct era confuso en la lista; vive en el detalle).
  //   · Prestador baja a subtexto bajo el folio: una fila sigue siendo un lote,
  //     no un prestador.
  const load = () => loadInto(list, () => listSubmissions({ ...st, size: CONFIG.PAGE_SIZE, realOnly: staff }), ({ data, count }) => html`
    <div class="table-wrap"><table class="t cards"><thead><tr>
      <th>Radicación</th>
      <th>ARS</th>
      <th>Período</th>
      <th class="n">Reclamaciones</th>
      <th class="n">Reclamado</th>
      <th>Factura</th>
      <th>Recibido</th>
      <th>Estado</th>
      <th class="n">Saldo</th>
    </tr></thead>
    <tbody>${data.map((s) => {
      const [lbl, cls] = subStatus(s.display_status);
      const d = daysTo(s.payment_deadline);
      const sinCodigo = s.provider_code_status && s.provider_code_status !== 'codificado';
      return html`<tr data-id="${s.id}" style="cursor:pointer">
        <td data-l="Radicación">
          <a href="#/radicaciones/${s.id}"><b class="mono">${s.folio}</b></a>${s.sequence > 1 ? html` <span class="pill">#${s.sequence}</span>` : ''}
          <div class="small muted" title="${s.provider_name}${staff && s.client_name ? ` · ${s.client_name}` : ''}">${s.provider_name}${staff && s.client_name ? html` · ${s.client_name}` : ''}</div>
        </td>
        <td data-l="ARS" title="${s.ars_name || ''}">
          ${s.ars_name || html`<span class="muted">—</span>`}
          ${sinCodigo ? html`<div><span class="pill bad" title="El prestador no tiene código en esta ARS">Prestador sin código</span></div>` : ''}
        </td>
        <td data-l="Período">${period(s.period)}</td>
        <td data-l="Reclamaciones" class="n">${s.lines ? num(s.lines) : html`<span class="muted">0</span>`}</td>
        <td data-l="Reclamado" class="n">${money(s.claimed)}</td>
        <td data-l="Factura">
          ${s.ncf ? html`<span class="mono small">${s.ncf}</span>` : html`<span class="muted">—</span>`}
          ${s.invoice_date ? html`<div class="small muted">${date(s.invoice_date)}</div>` : ''}
        </td>
        <td data-l="Recibido">
          ${s.submitted_on ? html`${date(s.submitted_on)}` : html`<span class="muted">—</span>`}
          ${s.ars_receipt_number ? html`<div class="small muted" title="Nº de acuse / recibido de la ARS">Acuse ${s.ars_receipt_number}</div>` : ''}
        </td>
        <td data-l="Estado"><span class="pill ${cls}" title="${lbl} · ${s.display_status}">${lbl}</span></td>
        <td data-l="Saldo" class="n">
          ${s.submitted_on ? money(s.balance) : html`<span class="muted">—</span>`}
          ${d != null && Number(s.balance) > 0 ? html`<div class="small" style="${d < 0 ? 'color:var(--bad);font-weight:600' : ''}">${d < 0 ? `Vencida hace ${-d} días` : `Vence en ${d} días`}</div>` : ''}
        </td></tr>`;
    })}</tbody></table></div>${pager(count, st.page)}`,
  { isEmpty: (r) => !r.data.length,
    empty: () => emptyView('Sin radicaciones', st.group === 'preparacion' ? 'No hay radicaciones en preparación.' : 'No hay radicaciones con estos filtros.',
      can('subs.create', ctx.role) ? html`<button class="btn primary" data-new>+ Nueva radicación</button>` : '') });

  $('#tabs', main).addEventListener('click', (e) => { const b = e.target.closest('[data-g]'); if (b) { st.group = b.dataset.g; st.page = 0; drawTabs(); load(); } });
  debounceSearch($('#q', main), st, load);
  $('#ars', main).addEventListener('change', (e) => { st.arsId = e.target.value; st.page = 0; load(); });
  $('#per', main).addEventListener('change', (e) => { st.period = e.target.value; st.page = 0; load(); });
  list.addEventListener('click', (e) => {
    const p = e.target.closest('[data-page]'); if (p) { st.page = Number(p.dataset.page); load(); return; }
    if (e.target.closest('[data-new]')) { createNew(); return; }
    const row = e.target.closest('tr[data-id]'); if (row && !e.target.closest('a')) location.hash = `#/radicaciones/${row.dataset.id}`;
  });
  const createNew = async () => {
    const { newSubmissionDialog } = await import('./submission-dialogs.js');
    try { const id = await newSubmissionDialog(); if (id) { toast('Radicación creada en Borrador', 'ok'); location.hash = `#/radicaciones/${id}`; } }
    catch (err) { toast(friendlyError(err), 'bad'); }
  };
  $('#new', main)?.addEventListener('click', createNew);
  load();
}
