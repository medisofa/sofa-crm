/** SOFA · 5.65 · Etapa 3 Fase B · Bandeja de solicitudes SIMON.
 *
 *  Lista los `simon_requests` generados al firmar un encuentro cuyo ARS tiene
 *  `requires_simon=true` y el procedimiento tiene mapping SIMON vía
 *  `cie10_suggestion_rules.simon`. Esta pantalla NO envía al portal MISPAS:
 *  es la bandeja operativa para que facturación anote el nº de referencia
 *  externo (cuando lo envíen fuera de SOFA) y marque el estado de vuelta.
 *
 *  Alcance intencional de la Fase B (dejado explícito aquí para evitar scope creep
 *  en el próximo PR):
 *   - NO hay envío automático a MISPAS (ni API ni portal).
 *   - NO hay reintentos ni timeouts: el estado lo mueve un humano.
 *   - NO hay anexo de archivos: la evidencia del envío vive fuera de SOFA por ahora.
 *  Lo anterior lo cubre la Etapa 4 cuando el equipo defina el canal de envío real.
 */
import { listSimonRequests, markSimonSent, resolveSimonRequest } from '../services/consultorio.js';
import { toast, friendlyError } from '../utils/ui.js';

const STATUS_LABEL = {
  pendiente_envio: 'Pendiente de envío',
  enviado: 'Enviado',
  aprobado: 'Aprobado',
  rechazado: 'Rechazado',
  anulado: 'Anulado'
};
const STATUS_TONE = { pendiente_envio: 'warn', enviado: 'brand', aprobado: 'ok', rechazado: 'bad', anulado: 'muted' };

const fmtTs = (iso) => iso ? new Date(iso).toLocaleString('es-DO', { dateStyle: 'short', timeStyle: 'short' }) : '—';

function ensureStyles() {
  if (document.getElementById('simon-css')) return;
  const style = document.createElement('style');
  style.id = 'simon-css';
  style.textContent = `
    .smn{display:flex;flex-direction:column;gap:14px;max-width:1120px;margin:0 auto}
    .smn h2{margin:0}
    .smn-sub{color:var(--muted,#5b6674);font-size:13px;margin-top:4px}
    .smn-bar{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
    .smn-bar button{all:unset;cursor:pointer;padding:6px 14px;border-radius:999px;font-size:12px;font-weight:500;border:1px solid var(--border,#e4e6e0);color:var(--muted,#5b6674);background:transparent}
    .smn-bar button.on{background:var(--primary,#1f6feb);color:#fff;border-color:transparent}
    .smn-table{width:100%;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px;overflow:hidden;font-size:13px}
    .smn-table thead th{background:var(--muted-bg,#f6f7f9);color:var(--muted,#5b6674);text-align:left;padding:10px 12px;font-size:11px;letter-spacing:.04em;text-transform:uppercase}
    .smn-table tbody td{padding:10px 12px;border-top:1px solid var(--border,#e4e6e0);vertical-align:top}
    .smn-table tbody tr:hover{background:rgba(31,111,235,.04)}
    .smn-code{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;background:#e6f0ff;color:#1557c0;padding:1px 6px;border-radius:4px;font-weight:600}
    .smn-pill{display:inline-flex;align-items:center;gap:5px;padding:2px 10px;border-radius:999px;font-size:11px;font-weight:500}
    .smn-pill.ok{background:#dff5e6;color:#0f9d58}
    .smn-pill.warn{background:#fff4e0;color:#d97706}
    .smn-pill.brand{background:#e6f0ff;color:#1f6feb}
    .smn-pill.bad{background:#fdecea;color:#c0392b}
    .smn-pill.muted{background:#eef0f3;color:#5b6674}
    .smn-dx{display:flex;flex-wrap:wrap;gap:4px}
    .smn-dx code{background:#f0f2f8;color:#1a1d24;padding:1px 6px;border-radius:4px;font-size:11px;font-weight:500}
    .smn-actions{display:flex;gap:6px;flex-wrap:wrap;justify-content:flex-end}
    .smn-btn{all:unset;cursor:pointer;font-size:12px;padding:4px 10px;border-radius:6px;background:var(--primary,#1f6feb);color:#fff}
    .smn-btn.sec{background:transparent;color:var(--primary,#1f6feb);border:1px solid var(--border,#e4e6e0)}
    .smn-btn.danger{background:#fdecea;color:#c0392b}
    .smn-btn:disabled{opacity:.5;cursor:not-allowed}
    .smn-empty{padding:30px 20px;text-align:center;color:var(--muted,#5b6674);font-size:13px}
    .smn-muted{color:var(--muted,#5b6674);font-size:11px}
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
  w.innerHTML = `
    <div>
      <h2>Solicitudes SIMON</h2>
      <div class="smn-sub">Bandeja de solicitudes generadas al firmar encuentros con ARS que requieren SIMON. Fase B: el envío a MISPAS se registra manualmente; la automatización llega en Etapa 4.</div>
    </div>
    <div class="smn-bar" id="smn-filters"></div>
    <div id="smn-list">Cargando…</div>
  `;
  root.appendChild(w);

  const filters = ['pendiente_envio', 'enviado', 'aprobado', 'rechazado', 'anulado'];
  let currentStatus = 'pendiente_envio';
  const barEl = w.querySelector('#smn-filters');
  const listEl = w.querySelector('#smn-list');

  const drawBar = () => {
    barEl.replaceChildren();
    for (const s of filters) {
      const b = document.createElement('button');
      b.textContent = STATUS_LABEL[s];
      if (s === currentStatus) b.classList.add('on');
      b.addEventListener('click', () => { currentStatus = s; drawBar(); load(); });
      barEl.appendChild(b);
    }
    const all = document.createElement('button');
    all.textContent = 'Todas';
    if (!currentStatus) all.classList.add('on');
    all.addEventListener('click', () => { currentStatus = null; drawBar(); load(); });
    barEl.appendChild(all);
  };

  const load = async () => {
    listEl.textContent = 'Cargando…';
    try {
      const rows = await listSimonRequests({ status: currentStatus });
      listEl.replaceChildren(renderTable(rows, load));
    } catch (e) {
      listEl.textContent = '';
      const err = document.createElement('div');
      err.className = 'smn-empty';
      err.textContent = friendlyError(e);
      listEl.appendChild(err);
    }
  };

  drawBar();
  await load();
}

function renderTable(rows, reload) {
  if (!rows || !rows.length) {
    const d = document.createElement('div');
    d.className = 'smn-empty';
    d.textContent = 'No hay solicitudes en este estado.';
    return d;
  }
  const t = document.createElement('table');
  t.className = 'smn-table';
  t.innerHTML = `
    <thead>
      <tr>
        <th>Creada</th><th>ARS</th><th>Procedimiento</th><th>SIMON</th>
        <th>CIE-10</th><th>Estado</th><th>Ref. externa</th><th></th>
      </tr>
    </thead>
    <tbody></tbody>`;
  const tbody = t.querySelector('tbody');
  for (const r of rows) {
    const tr = document.createElement('tr');
    const cie = (r.cie10_codes || []).map(c => `<code>${c}</code>`).join(' ');
    const procLabel = r.procedures?.description ? `${r.procedures.description}` : (r.procedure_id ? r.procedure_id.slice(0, 8) : '—');
    const procCode = r.procedures?.internal_code ? ` · ${r.procedures.internal_code}` : '';
    const arsName = r.ars?.name || '—';
    const tone = STATUS_TONE[r.status] || 'muted';
    tr.innerHTML = `
      <td>${fmtTs(r.created_at)}</td>
      <td>${arsName}</td>
      <td>${procLabel}<div class="smn-muted">${procCode.replace(/^ · /, '')}</div></td>
      <td><span class="smn-code"></span></td>
      <td><div class="smn-dx">${cie || '—'}</div></td>
      <td><span class="smn-pill ${tone}">${STATUS_LABEL[r.status] || r.status}</span>${r.sent_at ? `<div class="smn-muted">${fmtTs(r.sent_at)}</div>` : ''}</td>
      <td>${r.external_reference ? r.external_reference : '<span class="smn-muted">—</span>'}</td>
      <td><div class="smn-actions"></div></td>`;
    tr.querySelector('.smn-code').textContent = r.simon_code;
    const actions = tr.querySelector('.smn-actions');
    appendActions(actions, r, reload);
    tbody.appendChild(tr);
  }
  return t;
}

function appendActions(host, r, reload) {
  const mk = (cls, label, onClick, danger) => {
    const b = document.createElement('button');
    b.className = 'smn-btn' + (cls ? ' ' + cls : '') + (danger ? ' danger' : '');
    b.textContent = label;
    b.addEventListener('click', onClick);
    return b;
  };
  if (r.status === 'pendiente_envio') {
    host.appendChild(mk('', 'Marcar enviado', async () => {
      const ref = prompt('Referencia externa del envío SIMON (opcional):', '');
      if (ref === null) return;
      try { await markSimonSent(r.id, ref.trim(), null); toast('Marcado como enviado.'); reload(); }
      catch (e) { toast(friendlyError(e), 'error'); }
    }));
    host.appendChild(mk('sec', 'Anular', async () => {
      if (!confirm('¿Anular esta solicitud SIMON? No se podrá reabrir.')) return;
      try { await resolveSimonRequest(r.id, 'anulado', null, 'Anulado desde bandeja'); toast('Solicitud anulada.'); reload(); }
      catch (e) { toast(friendlyError(e), 'error'); }
    }, true));
  } else if (r.status === 'enviado') {
    host.appendChild(mk('', 'Aprobado', async () => {
      try { await resolveSimonRequest(r.id, 'aprobado'); toast('Marcado como aprobado.'); reload(); }
      catch (e) { toast(friendlyError(e), 'error'); }
    }));
    host.appendChild(mk('danger', 'Rechazado', async () => {
      const note = prompt('Motivo del rechazo:', '');
      if (note === null) return;
      try { await resolveSimonRequest(r.id, 'rechazado', null, note); toast('Marcado como rechazado.'); reload(); }
      catch (e) { toast(friendlyError(e), 'error'); }
    }));
  }
  // aprobado / rechazado / anulado: sin acciones (estado terminal)
}
