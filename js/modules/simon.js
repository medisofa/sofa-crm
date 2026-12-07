/** SOFA · 5.66 · Etapa 3 Fase B.1 · Referencia SIMON por línea de servicio.
 *
 *  Rectificación: SIMON es el nomenclador oficial de SISALRIL (prestaciones +
 *  prestadores), no un canal de reporte a un sistema externo. La versión
 *  anterior de esta pantalla (5.65) presentaba estados de envío que no
 *  correspondían a ningún proceso real.
 *
 *  Dos capas que la pantalla cruza:
 *   1. SIMON de la prestación (service_lines.simon_code_snapshot, poblado por
 *      capture_claim). Si falta → codificación debe mapearlo.
 *   2. SIMON del prestador con la ARS específica (provider_ars_codes.code con
 *      status='codificado'). Si falta o no está vigente → la ARS glosa la
 *      reclamación. Esto es dinero perdido para el consultorio: la pantalla
 *      lo marca en rojo con etiqueta "Glosará".
 *
 *  Sin acciones de envío: es referencia y alerta de glosa anticipada.
 */
import { listSimonReference } from '../services/consultorio.js';
import { activeArs } from '../services/claims.js';
import { friendlyError } from '../utils/ui.js';

const fmtDate = (iso) => iso ? new Date(iso + (iso.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('es-DO', { day: '2-digit', month: 'short', year: 'numeric' }) : '—';
const money = (n) => n != null ? Number(n).toLocaleString('es-DO', { minimumFractionDigits: 2 }) : '—';

function ensureStyles() {
  if (document.getElementById('simon-css')) return;
  const style = document.createElement('style');
  style.id = 'simon-css';
  style.textContent = `
    .smn{display:flex;flex-direction:column;gap:14px;max-width:1200px;margin:0 auto}
    .smn h2{margin:0}
    .smn-sub{color:var(--muted,#5b6674);font-size:13px;margin-top:4px}
    .smn-filters{display:flex;gap:10px;flex-wrap:wrap;align-items:flex-end;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px;padding:12px 14px}
    .smn-field{display:flex;flex-direction:column;gap:4px}
    .smn-field label{font-size:11px;color:var(--muted,#5b6674);text-transform:uppercase;letter-spacing:.04em;font-weight:600}
    .smn-field input,.smn-field select{border:1px solid var(--border,#e4e6e0);border-radius:8px;padding:6px 10px;font:inherit;font-size:13px;background:var(--bg,#fff);color:inherit;min-width:140px;box-sizing:border-box}
    .smn-field label.check{display:inline-flex;align-items:center;gap:6px;font-weight:500;text-transform:none;letter-spacing:0;font-size:13px;color:inherit}
    .smn-counts{color:var(--muted,#5b6674);font-size:12px;margin-left:auto}
    .smn-table{width:100%;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px;overflow:hidden;font-size:13px;border-collapse:collapse}
    .smn-table thead th{background:var(--muted-bg,#f6f7f9);color:var(--muted,#5b6674);text-align:left;padding:10px 12px;font-size:11px;letter-spacing:.04em;text-transform:uppercase}
    .smn-table tbody td{padding:10px 12px;border-top:1px solid var(--border,#e4e6e0);vertical-align:top}
    .smn-table tbody tr:hover{background:rgba(31,111,235,.04)}
    .smn-code{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;background:#e6f0ff;color:#1557c0;padding:1px 6px;border-radius:4px;font-weight:600}
    .smn-code.cups{background:#eef0f3;color:#5b6674}
    .smn-code.missing{background:#fff4e0;color:#d97706;font-weight:500}
    .smn-code.danger{background:#fdecea;color:#c0392b;font-weight:600}
    .smn-pill{display:inline-flex;align-items:center;gap:5px;padding:2px 10px;border-radius:999px;font-size:11px;font-weight:500;background:#eef0f3;color:#5b6674}
    .smn-pill.ok{background:#dff5e6;color:#0f9d58}
    .smn-pill.warn{background:#fff4e0;color:#d97706}
    .smn-pill.danger{background:#fdecea;color:#c0392b}
    .smn-row-risk{background:rgba(192,57,43,.06)}
    .smn-row-risk td:first-child{border-left:3px solid #c0392b}
    .smn-empty{padding:30px 20px;text-align:center;color:var(--muted,#5b6674);font-size:13px;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px}
    .smn-muted{color:var(--muted,#5b6674);font-size:11px;margin-top:2px}
    .smn-link{color:var(--primary,#1f6feb);text-decoration:none;font-weight:500}
    .smn-link:hover{text-decoration:underline}
    @media (max-width:720px){
      .smn-table thead{display:none}
      .smn-table tbody td{display:block;border:none;padding:4px 14px}
      .smn-table tbody tr{display:block;border-top:1px solid var(--border,#e4e6e0);padding:10px 0}
    }
  `;
  document.head.appendChild(style);
}

export async function render(root) {
  ensureStyles();
  root.replaceChildren();
  const w = document.createElement('div');
  w.className = 'smn';

  // Default: últimos 30 días.
  const today = new Date();
  const monthAgo = new Date(today); monthAgo.setDate(today.getDate() - 30);
  const iso = (d) => d.toISOString().slice(0, 10);

  w.innerHTML = `
    <div>
      <h2>Referencia SIMON</h2>
      <div class="smn-sub">Código SIMON asignado a cada línea de servicio (fuente: <code>service_lines.simon_code_snapshot</code>, poblado por <code>capture_claim</code> al firmar). Útil para facturación antes de radicar. Sin cola de envío: SIMON es nomenclador del catálogo.</div>
    </div>
    <div class="smn-filters">
      <div class="smn-field"><label for="smn-from">Desde</label><input id="smn-from" type="date" value="${iso(monthAgo)}"></div>
      <div class="smn-field"><label for="smn-to">Hasta</label><input id="smn-to" type="date" value="${iso(today)}"></div>
      <div class="smn-field"><label for="smn-ars">ARS</label><select id="smn-ars"><option value="">Todas</option></select></div>
      <div class="smn-field"><label class="check"><input id="smn-only" type="checkbox"> Solo con SIMON asignado</label></div>
      <div class="smn-field"><label class="check"><input id="smn-risk" type="checkbox"> Solo en riesgo de glosa</label></div>
      <button class="smn-link" id="smn-reload" style="padding:6px 14px;border:1px solid var(--border,#e4e6e0);border-radius:8px;background:transparent;cursor:pointer;font-size:13px">Actualizar</button>
      <div class="smn-counts" id="smn-counts"></div>
    </div>
    <div id="smn-list">Cargando…</div>
  `;
  root.appendChild(w);

  const $ = (sel) => w.querySelector(sel);

  // Poblar ARS
  try {
    const arsList = await activeArs();
    const sel = $('#smn-ars');
    for (const a of (arsList || [])) {
      const o = document.createElement('option');
      o.value = a.id; o.textContent = a.name;
      sel.appendChild(o);
    }
  } catch { /* no bloqueante */ }

  const load = async () => {
    const dateFrom = $('#smn-from').value;
    const dateTo = $('#smn-to').value;
    const arsId = $('#smn-ars').value || null;
    const onlyWithSimon = $('#smn-only').checked;
    const onlyAtRisk = $('#smn-risk').checked;
    $('#smn-list').textContent = 'Cargando…';
    try {
      const rows = await listSimonReference({ dateFrom, dateTo, arsId, onlyWithSimon, onlyAtRisk, limit: 500 });
      $('#smn-list').replaceChildren(renderTable(rows));
      const withSimon = rows.filter(r => r.simon_code_snapshot).length;
      const atRisk = rows.filter(r => r.will_glose).length;
      $('#smn-counts').textContent = `${rows.length} línea(s) · ${withSimon} con SIMON · ${rows.length - withSimon} sin SIMON · ${atRisk} en riesgo de glosa`;
    } catch (e) {
      $('#smn-list').replaceChildren();
      const err = document.createElement('div');
      err.className = 'smn-empty';
      err.textContent = friendlyError(e);
      $('#smn-list').appendChild(err);
    }
  };

  $('#smn-reload').addEventListener('click', load);
  $('#smn-from').addEventListener('change', load);
  $('#smn-to').addEventListener('change', load);
  $('#smn-ars').addEventListener('change', load);
  $('#smn-only').addEventListener('change', load);
  $('#smn-risk').addEventListener('change', load);
  await load();
}

function renderTable(rows) {
  if (!rows || !rows.length) {
    const d = document.createElement('div');
    d.className = 'smn-empty';
    d.textContent = 'No hay líneas en el rango seleccionado.';
    return d;
  }
  const t = document.createElement('table');
  t.className = 'smn-table';
  t.innerHTML = `
    <thead>
      <tr>
        <th>Fecha</th><th>Paciente</th><th>ARS</th><th>Prestador</th><th>Procedimiento</th>
        <th>SIMON prestación</th><th>SIMON prestador</th><th>CUPS</th><th>Monto</th><th>Reclamación</th>
      </tr>
    </thead>
    <tbody></tbody>`;
  const tbody = t.querySelector('tbody');

  const statusLabel = (s) => ({
    sin_codigo: 'sin código',
    en_preparacion: 'en preparación',
    solicitado: 'solicitado',
    pendiente_respuesta: 'pendiente respuesta',
    codificado: 'vigente',
    rechazado: 'rechazado'
  })[s] || s || '—';

  for (const r of rows) {
    const tr = document.createElement('tr');
    if (r.will_glose) tr.className = 'smn-row-risk';
    const procDesc = r.procedures?.description || r.service_name_snapshot || (r.procedure_id ? r.procedure_id.slice(0, 8) : '—');
    const procCode = r.procedures?.internal_code || '';
    const arsName = r.submissions?.ars?.name || '—';
    const simon = r.simon_code_snapshot;
    const cups = r.cups_code_snapshot;
    const claimStatus = r.claim_status || '—';
    const claimPill = /pag|cerr/i.test(claimStatus) ? 'ok' : /espera|pendiente|preparacion/i.test(claimStatus) ? 'warn' : '';

    // Prestador
    let prestadorCell = '<span class="smn-muted">—</span>';
    if (r.provider_name) {
      prestadorCell = `${r.provider_name}${r.provider_exequatur ? `<div class="smn-muted">Exequátur ${r.provider_exequatur}</div>` : ''}`;
    }

    // SIMON del prestador (con la ARS de la línea)
    let provSimonCell;
    if (!r.provider_id) {
      provSimonCell = '<span class="smn-muted">sin prestador</span>';
    } else if (r.will_glose) {
      const statusTxt = statusLabel(r.provider_ars_status);
      const arsId = r.submissions?.ars_id;
      const link = `#/simon-prestadores?provider=${r.provider_id}${arsId ? `&ars=${arsId}` : ''}`;
      provSimonCell = `<span class="smn-code danger">${r.provider_simon_code || 'sin código'}</span><div><span class="smn-pill danger">Glosará</span></div><div class="smn-muted">${statusTxt}</div><div><a class="smn-link" href="${link}">Gestionar SIMON →</a></div>`;
    } else {
      provSimonCell = `<span class="smn-code"></span><div><span class="smn-pill ok">vigente</span></div>`;
    }

    tr.innerHTML = `
      <td>${fmtDate(r.service_date)}</td>
      <td>${r.patient_name || '—'}${r.member_number ? `<div class="smn-muted">NSS ${r.member_number}</div>` : ''}</td>
      <td>${arsName}</td>
      <td>${prestadorCell}</td>
      <td>${procDesc}${procCode ? `<div class="smn-muted">${procCode}</div>` : ''}</td>
      <td>${simon ? `<span class="smn-code js-simon"></span>` : `<span class="smn-code missing">sin SIMON</span>`}</td>
      <td class="js-provsimon">${provSimonCell}</td>
      <td>${cups ? `<span class="smn-code cups"></span>` : `<span class="smn-muted">—</span>`}</td>
      <td style="text-align:right;font-variant-numeric:tabular-nums">${money(r.amount)}</td>
      <td>${r.claim_folio ? `<a class="smn-link" href="#/reclamaciones/${r.id}">${r.claim_folio}</a><div><span class="smn-pill ${claimPill}">${claimStatus}</span></div>` : '<span class="smn-muted">—</span>'}</td>`;
    if (simon) tr.querySelector('.js-simon').textContent = simon;
    if (cups) tr.querySelector('.smn-code.cups').textContent = cups;
    // Rellenar código SIMON prestador vigente (evita HTML injection)
    if (r.provider_id && !r.will_glose && r.provider_simon_code) {
      const span = tr.querySelector('.js-provsimon .smn-code');
      if (span) span.textContent = r.provider_simon_code;
    }
    tbody.appendChild(tr);
  }
  return t;
}
