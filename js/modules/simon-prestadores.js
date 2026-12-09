/** SOFA · 5.67 · Etapa 4 · Gestión de códigos SIMON del prestador por ARS.
 *
 *  Pantalla operativa para ADMIN y Facturación: convertir la alerta
 *  "Glosará" de #/simon en workflow. Para cada par (médico × ARS)
 *  se registra el código SIMON asignado por SISALRIL/la ARS y su
 *  estado en el ciclo de solicitud.
 *
 *  Tabla: public.provider_ars_codes. RLS: INSERT/UPDATE requiere
 *  super_admin/admin/billing (política provider_ars_codes_update).
 *
 *  Deep-link soportado:
 *    #/simon-prestadores?provider=<uuid>&ars=<uuid>
 *  Abre la pantalla con la fila preseleccionada, o con el formulario
 *  de alta preargado cuando el par aún no existe.
 */
import { html } from '../utils/dom.js';
import { formDialog, opt, friendlyError, toast, requireFields } from '../utils/ui.js';
import { activeArs } from '../services/claims.js';
import { activeProviders } from '../services/submissions.js';
import { listProviderArsCodes, upsertProviderArsCode } from '../services/providersSimon.js';

const STATUSES = [
  { v: 'sin_codigo', label: 'Sin código', pill: 'danger' },
  { v: 'en_preparacion', label: 'En preparación', pill: 'warn' },
  { v: 'solicitado', label: 'Solicitado', pill: 'warn' },
  { v: 'pendiente_respuesta', label: 'Pendiente respuesta', pill: 'warn' },
  { v: 'codificado', label: 'Codificado (vigente)', pill: 'ok' },
  { v: 'rechazado', label: 'Rechazado', pill: 'danger' }
];
const STATUS_META = Object.fromEntries(STATUSES.map(s => [s.v, s]));

const fmtDate = (iso) => iso ? new Date(iso + (iso.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('es-DO', { day: '2-digit', month: 'short', year: 'numeric' }) : '—';

function ensureStyles() {
  if (document.getElementById('spr-css')) return;
  const style = document.createElement('style');
  style.id = 'spr-css';
  style.textContent = `
    .spr{display:flex;flex-direction:column;gap:14px;max-width:1200px;margin:0 auto}
    .spr h2{margin:0}
    .spr-sub{color:var(--muted,#5b6674);font-size:13px;margin-top:4px}
    .spr-filters{display:flex;gap:10px;flex-wrap:wrap;align-items:flex-end;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px;padding:12px 14px}
    .spr-field{display:flex;flex-direction:column;gap:4px}
    .spr-field label{font-size:11px;color:var(--muted,#5b6674);text-transform:uppercase;letter-spacing:.04em;font-weight:600}
    .spr-field input,.spr-field select{border:1px solid var(--border,#e4e6e0);border-radius:8px;padding:6px 10px;font:inherit;font-size:13px;background:var(--bg,#fff);color:inherit;min-width:160px;box-sizing:border-box}
    .spr-field label.check{display:inline-flex;align-items:center;gap:6px;font-weight:500;text-transform:none;letter-spacing:0;font-size:13px;color:inherit}
    .spr-counts{color:var(--muted,#5b6674);font-size:12px;margin-left:auto}
    .spr-btn{padding:6px 14px;border:1px solid var(--border,#e4e6e0);border-radius:8px;background:transparent;cursor:pointer;font-size:13px;color:inherit}
    .spr-btn.primary{background:var(--primary,#1f6feb);color:#fff;border-color:transparent}
    .spr-table{width:100%;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px;overflow:hidden;font-size:13px;border-collapse:collapse}
    .spr-table thead th{background:var(--muted-bg,#f6f7f9);color:var(--muted,#5b6674);text-align:left;padding:10px 12px;font-size:11px;letter-spacing:.04em;text-transform:uppercase}
    .spr-table tbody td{padding:10px 12px;border-top:1px solid var(--border,#e4e6e0);vertical-align:top}
    .spr-table tbody tr:hover{background:rgba(31,111,235,.04);cursor:pointer}
    .spr-code{font-family:ui-monospace,Menlo,Consolas,monospace;font-size:12px;background:#e6f0ff;color:#1557c0;padding:1px 6px;border-radius:4px;font-weight:600}
    .spr-code.danger{background:#fdecea;color:#c0392b}
    .spr-pill{display:inline-flex;align-items:center;gap:5px;padding:2px 10px;border-radius:999px;font-size:11px;font-weight:500;background:#eef0f3;color:#5b6674}
    .spr-pill.ok{background:#dff5e6;color:#0f9d58}
    .spr-pill.warn{background:#fff4e0;color:#d97706}
    .spr-pill.danger{background:#fdecea;color:#c0392b}
    .spr-row-missing td:first-child{border-left:3px solid #c0392b}
    .spr-muted{color:var(--muted,#5b6674);font-size:11px;margin-top:2px}
    .spr-empty{padding:30px 20px;text-align:center;color:var(--muted,#5b6674);font-size:13px;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px}
    @media (max-width:720px){
      .spr-table thead{display:none}
      .spr-table tbody td{display:block;border:none;padding:4px 14px}
      .spr-table tbody tr{display:block;border-top:1px solid var(--border,#e4e6e0);padding:10px 0}
    }
  `;
  document.head.appendChild(style);
}

// Lee ?provider=X&ars=Y del hash (#/simon-prestadores?provider=...&ars=...)
function readHashParams() {
  const h = location.hash || '';
  const q = h.includes('?') ? h.slice(h.indexOf('?') + 1) : '';
  const p = new URLSearchParams(q);
  return { providerId: p.get('provider') || null, arsId: p.get('ars') || null };
}

export async function render(root) {
  ensureStyles();
  root.replaceChildren();
  const w = document.createElement('div');
  w.className = 'spr';
  w.innerHTML = `
    <div>
      <h2>Códigos SIMON del prestador</h2>
      <div class="spr-sub">Cada médico necesita un código SIMON distinto con cada ARS. Sin código vigente, la ARS <strong>glosa</strong> la reclamación. Esta pantalla gestiona el ciclo: en preparación → solicitado → pendiente respuesta → codificado (o rechazado).</div>
    </div>
    <div class="spr-filters">
      <div class="spr-field"><label for="spr-prov">Prestador</label><select id="spr-prov"><option value="">Todos</option></select></div>
      <div class="spr-field"><label for="spr-ars">ARS</label><select id="spr-ars"><option value="">Todas</option></select></div>
      <div class="spr-field"><label for="spr-status">Status</label><select id="spr-status"><option value="">Todos</option>${STATUSES.map(s => `<option value="${s.v}">${s.label}</option>`).join('')}</select></div>
      <div class="spr-field"><label for="spr-search">Buscar</label><input id="spr-search" type="search" placeholder="Nombre, ARS, código, Nº solicitud…"></div>
      <div class="spr-field"><label class="check"><input id="spr-missing" type="checkbox"> Solo faltantes (no codificados)</label></div>
      <button class="spr-btn" id="spr-reload">Actualizar</button>
      <button class="spr-btn primary" id="spr-new">+ Registrar par</button>
      <div class="spr-counts" id="spr-counts"></div>
    </div>
    <div id="spr-list">Cargando…</div>
  `;
  root.appendChild(w);
  const sel = (q) => w.querySelector(q);

  // Cargar catálogos (ARS + proveedores activos)
  let providers = [];
  let arsList = [];
  try {
    [providers, arsList] = await Promise.all([activeProviders(''), activeArs()]);
  } catch (e) {
    sel('#spr-list').replaceChildren();
    const err = document.createElement('div');
    err.className = 'spr-empty';
    err.textContent = friendlyError(e);
    sel('#spr-list').appendChild(err);
    return;
  }
  const provSel = sel('#spr-prov'); const arsSel = sel('#spr-ars');
  for (const p of (providers || [])) { const o = document.createElement('option'); o.value = p.id; o.textContent = p.full_name; provSel.appendChild(o); }
  for (const a of (arsList || [])) { const o = document.createElement('option'); o.value = a.id; o.textContent = a.name; arsSel.appendChild(o); }

  // Deep-link: si el hash trae provider=X&ars=Y, preselecciona filtros
  const dl = readHashParams();
  if (dl.providerId) provSel.value = dl.providerId;
  if (dl.arsId) arsSel.value = dl.arsId;

  const load = async () => {
    const providerId = provSel.value || null;
    const arsId = arsSel.value || null;
    const status = sel('#spr-status').value || null;
    const onlyMissing = sel('#spr-missing').checked;
    const search = sel('#spr-search').value.trim();
    sel('#spr-list').textContent = 'Cargando…';
    try {
      const rows = await listProviderArsCodes({ providerId, arsId, status, onlyMissing, search });
      sel('#spr-list').replaceChildren(renderTable(rows, { providers, arsList, onEdit: (row) => openForm({ providers, arsList, row }).then((r) => { if (r) load(); }) }));
      const missing = rows.filter(r => r.status !== 'codificado').length;
      sel('#spr-counts').textContent = `${rows.length} par(es) · ${rows.length - missing} vigentes · ${missing} faltantes`;
    } catch (e) {
      sel('#spr-list').replaceChildren();
      const err = document.createElement('div');
      err.className = 'spr-empty';
      err.textContent = friendlyError(e);
      sel('#spr-list').appendChild(err);
    }
  };

  // Si el deep-link trae un par que no existe aún, abrir el formulario de alta tras el primer load.
  const dlOffersCreate = !!(dl.providerId && dl.arsId);

  sel('#spr-reload').addEventListener('click', load);
  sel('#spr-prov').addEventListener('change', load);
  sel('#spr-ars').addEventListener('change', load);
  sel('#spr-status').addEventListener('change', load);
  sel('#spr-missing').addEventListener('change', load);
  sel('#spr-search').addEventListener('input', () => { clearTimeout(load._t); load._t = setTimeout(load, 300); });
  sel('#spr-new').addEventListener('click', () => openForm({ providers, arsList, row: null }).then((r) => { if (r) load(); }));

  await load();

  if (dlOffersCreate) {
    // Verificar si el par ya existe; si no, ofrecer alta con los campos precargados.
    try {
      const existing = await listProviderArsCodes({ providerId: dl.providerId, arsId: dl.arsId, limit: 1 });
      if (!existing.length) {
        openForm({ providers, arsList, row: null, preset: { provider_id: dl.providerId, ars_id: dl.arsId } }).then((r) => { if (r) load(); });
      }
    } catch { /* silencio */ }
  }
}

function renderTable(rows, { onEdit }) {
  if (!rows || !rows.length) {
    const d = document.createElement('div');
    d.className = 'spr-empty';
    d.textContent = 'No hay pares (prestador × ARS) con esos filtros. Use "+ Registrar par" para crear el primero.';
    return d;
  }
  const t = document.createElement('table');
  t.className = 'spr-table';
  t.innerHTML = `
    <thead>
      <tr>
        <th>Prestador</th><th>ARS</th><th>Código SIMON</th><th>Status</th>
        <th>Nº solicitud</th><th>Solicitado</th><th>Concedido</th><th>Actualizado</th>
      </tr>
    </thead>
    <tbody></tbody>`;
  const tbody = t.querySelector('tbody');
  for (const r of rows) {
    const tr = document.createElement('tr');
    const missing = r.status !== 'codificado';
    if (missing) tr.className = 'spr-row-missing';
    const meta = STATUS_META[r.status] || { label: r.status || '—', pill: '' };
    const codeHtml = r.code
      ? `<span class="spr-code ${missing ? 'danger' : ''}"></span>`
      : `<span class="spr-pill danger">sin código</span>`;
    tr.innerHTML = `
      <td>${r.providers?.full_name || '—'}${r.providers?.exequatur ? `<div class="spr-muted">Exequátur ${r.providers.exequatur}</div>` : ''}</td>
      <td>${r.ars?.name || '—'}</td>
      <td>${codeHtml}</td>
      <td><span class="spr-pill ${meta.pill}">${meta.label}</span>${r.rejection_reason ? `<div class="spr-muted">${r.rejection_reason}</div>` : ''}</td>
      <td>${r.request_number || '—'}</td>
      <td>${fmtDate(r.requested_on)}</td>
      <td>${fmtDate(r.granted_on)}</td>
      <td>${fmtDate(r.updated_at)}</td>`;
    if (r.code) tr.querySelector('.spr-code').textContent = r.code;
    tr.addEventListener('click', () => onEdit(r));
    tbody.appendChild(tr);
  }
  return t;
}

async function openForm({ providers, arsList, row, preset }) {
  const isEdit = !!row;
  const initial = row || preset || {};
  const body = html`<div class="form-grid">
      <div class="field"><label>Prestador *</label>
        <select name="provider_id" ${isEdit ? 'disabled' : ''} required>
          <option value="">— Seleccionar —</option>
          ${providers.map(p => opt(p.id, p.full_name, initial.provider_id))}
        </select>
      </div>
      <div class="field"><label>ARS *</label>
        <select name="ars_id" ${isEdit ? 'disabled' : ''} required>
          <option value="">— Seleccionar —</option>
          ${arsList.map(a => opt(a.id, a.name, initial.ars_id))}
        </select>
      </div>
      <div class="field"><label>Status *</label>
        <select name="status" required>
          ${STATUSES.map(s => opt(s.v, s.label, initial.status || 'en_preparacion'))}
        </select>
      </div>
      <div class="field"><label>Código SIMON asignado</label>
        <input name="code" type="text" value="${initial.code || ''}" placeholder="p.ej. 20116" maxlength="40">
      </div>
      <div class="field"><label>Nº solicitud SISALRIL / ARS</label>
        <input name="request_number" type="text" value="${initial.request_number || ''}" maxlength="80">
      </div>
      <div class="field"><label>Fecha de solicitud</label>
        <input name="requested_on" type="date" value="${initial.requested_on || ''}">
      </div>
      <div class="field"><label>Fecha de concesión</label>
        <input name="granted_on" type="date" value="${initial.granted_on || ''}">
      </div>
      <div class="field" data-reject-only><label>Motivo de rechazo</label>
        <input name="rejection_reason" type="text" value="${initial.rejection_reason || ''}" maxlength="200" placeholder="p.ej. Exequátur vencido">
      </div>
      <div class="field"><label>Notas</label>
        <textarea name="notes" rows="2" maxlength="500">${initial.notes || ''}</textarea>
      </div>
    </div>`;
  return formDialog({
    title: isEdit ? 'Editar código SIMON del prestador' : 'Registrar código SIMON del prestador',
    body,
    wide: true,
    submitLabel: 'Guardar',
    onOpen: (form) => {
      // 5.68.7 · El servidor ya descarta `rejection_reason` cuando status ≠ 'rechazado'
      // (ver línea 274 abajo), pero mostrar el campo editable en ese caso era una
      // trampa: el usuario podía llenarlo y la nota se perdía en silencio al guardar.
      // Ahora el campo solo existe en el DOM visible cuando el status es 'rechazado',
      // y si el usuario vuelve a otro status, su valor se limpia para que FormData no
      // mande un string que el servidor va a ignorar de todos modos.
      const statusSel = form.elements.status;
      const rejectWrap = form.querySelector('[data-reject-only]');
      const rejectInput = form.elements.rejection_reason;
      if (!statusSel || !rejectWrap || !rejectInput) return;
      const sync = () => {
        const show = statusSel.value === 'rechazado';
        rejectWrap.hidden = !show;
        if (!show) rejectInput.value = '';
      };
      statusSel.addEventListener('change', sync);
      sync();
    },
    onSubmit: async (data, form) => {
      if (!isEdit && !requireFields(form, ['provider_id', 'ars_id', 'status'])) return false;
      // Cuando los selects van en modo disabled, FormData los omite — recupérelos del row original.
      const provider_id = data.provider_id || initial.provider_id;
      const ars_id = data.ars_id || initial.ars_id;
      const provider = providers.find(p => p.id === provider_id);
      if (!provider) throw new Error('Prestador no encontrado.');
      const payload = {
        organization_id: row?.organization_id || provider.organization_id,
        provider_id, ars_id,
        status: data.status,
        code: data.code,
        request_number: data.request_number,
        requested_on: data.requested_on || null,
        granted_on: data.granted_on || null,
        rejection_reason: data.status === 'rechazado' ? data.rejection_reason : null,
        notes: data.notes
      };
      const saved = await upsertProviderArsCode(payload);
      toast(`Guardado: ${saved.providers?.full_name || ''} × ${saved.ars?.name || ''}`);
      return saved;
    }
  });
}
