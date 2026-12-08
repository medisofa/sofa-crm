/** SOFA · Radicaciones: listado con filtros y cifras */
import { html, render as paint, $, debounceSearch } from '../utils/dom.js';
import { loadInto, emptyView, toast, friendlyError, opt } from '../utils/ui.js';
import { listSubmissions, submissionSummary, GROUPS } from '../services/submissions.js';
import { listArs } from '../services/catalog.js';
import { money, num, date, period, todayISO } from '../utils/formatters.js';
import { subStatus } from '../utils/constants.js';
import { can, isStaff } from '../utils/permissions.js';
import { CONFIG } from '../config.js';
import { pager } from '../utils/pager.js';

const daysTo = (iso) => (iso ? Math.round((new Date(`${iso}T00:00:00`) - new Date(`${todayISO()}T00:00:00`)) / 86400000) : null);

export async function render(main, ctx) {
  if (ctx.arg) { const m = await import('./submission.js'); return m.render(main, ctx); }
  const staff = isStaff(ctx.role);
  // 5.51.0 · groupByArs: toggle para ver los lotes agrupados por ARS con totales por
  // grupo. Útil porque cada ARS tiene su propio proceso, plazo y acuses, y operaciones
  // trabaja por ARS a diario. En modo agrupado no paginamos: pedimos hasta 300 lotes.
  const st = { group: staff && ctx.role !== 'auditor' ? 'preparacion' : 'todas', arsId: '', period: '', q: '', page: 0, groupByArs: false };
  paint(main, html`
    <div class="page-head"><div class="t"><h2>Radicaciones</h2><p>Desglose de los servicios de cada mes por prestador y ARS, desde la recepción hasta el cobro.</p></div>
      ${can('subs.create', ctx.role) ? html`<button class="btn primary" id="new">+ Nueva radicación</button>` : ''}</div>
    <div class="grid kpis" id="k"></div>
    <div class="tabs" id="tabs" role="group" aria-label="Estado" style="margin-top:14px"></div>
    <div class="toolbar">
      <label class="sr-only" for="q">Buscar</label><input class="input grow" id="q" type="search" placeholder="Folio, prestador o cliente">
      <label class="sr-only" for="ars">ARS</label><select class="input" id="ars" style="width:auto"><option value="">Todas las ARS</option></select>
      <label class="sr-only" for="per">Período</label><input class="input" id="per" type="month" style="width:auto" max="${todayISO().slice(0, 7)}">
      <button class="btn" id="groupBtn" type="button" aria-pressed="false" title="Agrupa los lotes por ARS con totales por grupo">Agrupar por ARS</button>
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

  const GROUP_PAGE = 300;   // Tope de lotes al agrupar por ARS. Más que suficiente para operaciones diarias.
  // 5.51 · Renderiza la tabla de lotes (mismas 9 columnas, sin thead cuando va dentro de un grupo).
  const tableFor = (rows, { withHead = true } = {}) => html`<div class="table-wrap"><table class="t cards">
    ${withHead ? html`<thead><tr>
      <th>Radicación</th>
      <th>ARS</th>
      <th>Período</th>
      <th class="n">Reclamaciones</th>
      <th class="n">Reclamado</th>
      <th>Factura</th>
      <th>Recibido</th>
      <th>Estado</th>
      <th class="n">Saldo</th>
    </tr></thead>` : ''}
    <tbody>${rows.map((s) => {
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
    })}</tbody></table></div>`;

  // 5.51 · Agrupa las filas por ARS (ars_id). Las de Privado/sin ARS caen en __sin_ars__.
  // Se calculan totales del grupo: n_lotes, lines, claimed, balance.
  const groupByArs = (data) => {
    const map = new Map();
    for (const s of data) {
      const key = s.ars_id || '__sin_ars__';
      let g = map.get(key);
      if (!g) {
        g = { key, ars_id: s.ars_id || null, ars_name: s.ars_name || 'Sin ARS · pago privado',
              rows: [], lines: 0, claimed: 0, balance: 0, open_count: 0 };
        map.set(key, g);
      }
      g.rows.push(s);
      g.lines += Number(s.lines || 0);
      g.claimed += Number(s.claimed || 0);
      // Solo sumamos saldo de los lotes ya radicados (los borradores no tienen saldo real).
      if (s.submitted_on) { g.balance += Number(s.balance || 0); g.open_count += 1; }
    }
    // Ordenar: con ARS primero (por monto reclamado desc), "sin ARS" al final.
    return [...map.values()].sort((a, b) => {
      const aNull = !a.ars_id, bNull = !b.ars_id;
      if (aNull !== bNull) return aNull ? 1 : -1;
      return b.claimed - a.claimed;
    });
  };

  const load = () => {
    const agrupado = st.groupByArs;
    const size = agrupado ? GROUP_PAGE : CONFIG.PAGE_SIZE;
    return loadInto(list, () => listSubmissions({ ...st, size, realOnly: staff }), ({ data, count }) => {
      if (!agrupado) return html`${tableFor(data)}${pager(count, st.page)}`;
      // Vista agrupada
      const groups = groupByArs(data);
      const overflow = count > data.length;
      return html`
        ${overflow ? html`<p class="note warn" style="margin:12px 0">Mostrando los <b>${num(data.length)}</b> lotes más recientes de ${num(count)} totales. Filtra por período o ARS para acotar.</p>` : ''}
        <div class="rad-groups" style="display:flex;flex-direction:column;gap:14px;margin-top:10px">
        ${groups.map((g) => html`<details open class="rad-group" style="border:1px solid var(--border,#e3e8ef);border-radius:8px;background:var(--card,#fff)">
          <summary style="cursor:pointer;padding:14px 16px;list-style:none;display:flex;flex-wrap:wrap;gap:12px;align-items:center;justify-content:space-between">
            <div style="display:flex;align-items:center;gap:10px;min-width:220px">
              <span aria-hidden="true" class="rad-group-caret" style="font-size:14px;color:var(--muted,#5b6674);transition:transform .15s">▸</span>
              <b style="font-size:16px">${g.ars_name}</b>
              <span class="pill">${num(g.rows.length)} ${g.rows.length === 1 ? 'lote' : 'lotes'}</span>
            </div>
            <div style="display:flex;gap:18px;flex-wrap:wrap;font-size:13px;color:var(--muted,#5b6674)">
              <span><b style="color:var(--fg,#1d2733)">${num(g.lines)}</b> reclamaciones</span>
              <span>Reclamado <b style="color:var(--fg,#1d2733)">${money(g.claimed)}</b></span>
              ${g.open_count ? html`<span>Saldo pendiente <b style="color:${g.balance > 0 ? 'var(--bad,#b91c1c)' : 'var(--fg,#1d2733)'}">${money(g.balance)}</b></span>` : ''}
            </div>
          </summary>
          ${tableFor(g.rows, { withHead: true })}
        </details>`)}
        </div>
        <style>.rad-group[open] .rad-group-caret { transform: rotate(90deg); }</style>`;
    }, { isEmpty: (r) => !r.data.length,
         empty: () => emptyView('Sin radicaciones', st.group === 'preparacion' ? 'No hay radicaciones en preparación.' : 'No hay radicaciones con estos filtros.',
           can('subs.create', ctx.role) ? html`<button class="btn primary" data-new>+ Nueva radicación</button>` : '') });
  };

  $('#tabs', main).addEventListener('click', (e) => { const b = e.target.closest('[data-g]'); if (b) { st.group = b.dataset.g; st.page = 0; drawTabs(); load(); } });
  debounceSearch($('#q', main), st, load);
  $('#ars', main).addEventListener('change', (e) => { st.arsId = e.target.value; st.page = 0; load(); });
  $('#per', main).addEventListener('change', (e) => { st.period = e.target.value; st.page = 0; load(); });
  // 5.51 · Toggle "Agrupar por ARS": alterna entre vista plana (paginada) y vista agrupada (hasta 300 lotes).
  const groupBtn = $('#groupBtn', main);
  groupBtn.addEventListener('click', () => {
    st.groupByArs = !st.groupByArs;
    st.page = 0;
    groupBtn.setAttribute('aria-pressed', String(st.groupByArs));
    groupBtn.textContent = st.groupByArs ? 'Vista en lista' : 'Agrupar por ARS';
    groupBtn.classList.toggle('primary', st.groupByArs);
    load();
  });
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
