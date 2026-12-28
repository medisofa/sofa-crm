/** SOFA · Ficha de una radicación: factura, validación, servicios, expediente digital e historial */
import { viewAsState } from '../utils/view-as-state.js';
import { html, render as paint, raw, $ } from '../utils/dom.js';
import { loadingView, emptyView, errorView, toast, friendlyError, confirmDialog, busy, fieldError, opt } from '../utils/ui.js';
import {
  getSubmission, listLines, lineChecklist, requirements, documentTypes, lineChecks, transitionsFrom, statusHistory,
  validateSubmission, changeStatus, updateSubmission, deleteSubmission, deleteLine, profileNames, organizationContact,
  setLegalRetention
} from '../services/submissions.js';
import { listDocuments, uploadDocument, openDocument, deleteDocument, fileProblem, sizeLabel } from '../services/documents.js';
import { money, num, date, dateTime, period, todayISO } from '../utils/formatters.js';
import { subStatus, TRANSITION_LABELS, CODE_STATUS, ECF_DGII, ECF_CLIENT } from '../utils/constants.js';
import { can, isStaff } from '../utils/permissions.js';
import { isNCF } from '../utils/validation.js';
import { waLink } from '../utils/whatsapp.js';
import { downloadCsv } from '../utils/filters.js';
import { lineDialog, importDialog, checklistDialog, radicarDialog, overrideDialog, commentDialog } from './submission-dialogs.js';
import { listGlosas, submissionPayments } from '../services/finance.js';
import { glosaStatus, claimStatus, DELIVERY_METHODS } from '../utils/constants.js';
import { getFiscal, fiscalCheck, saveFiscal, authorizeFiscalDifference, submissionLineAllocations, submissionFamily, submissionClaimMoney, claimDuplicateCandidates, reviewClaimDuplicate } from '../services/claims.js';
import { getDelivery, markSubmissionSent } from '../services/dossier.js';
import { ensureSubmissionQualityStyles, submissionQualityPanel } from './submission-quality.js';

const DUP_REVIEW_LABELS = { ambas_validas: 'Ambas válidas', duplicado_confirmado: 'Duplicado confirmado', dato_corregido: 'Dato corregido', no_duplicado: 'No es duplicado' };
const EDITABLE = ['borrador', 'recibida', 'pendiente_documentos', 'en_depuracion'];
const daysTo = (iso) => (iso ? Math.round((new Date(`${iso}T00:00:00`) - new Date(`${todayISO()}T00:00:00`)) / 86400000) : null);
const kv = (pairs) => html`<dl class="kv">${pairs.map(([k, v]) => html`<dt>${k}</dt><dd>${v || '—'}</dd>`)}</dl>`;

// Solo el 15 % del aprobado puede proponerse como ISR. La coincidencia
// aritmética no identifica la obligación fiscal, que requiere constancia.
function retentionQuote(sub, ctx) {
  if (!sub?.submitted_on || ctx.viewAs || viewAsState.active ||
      !['super_admin', 'admin', 'billing'].includes(ctx.role)) return null;
  const values = [sub.claimed, sub.glosa_accepted, sub.paid, sub.balance, sub.legal_retention];
  if (values.some(v => v == null || String(v).trim() === '' || !Number.isFinite(Number(v)) || Number(v) < 0)) return null;
  const [claimed, accepted, paid, balance, retained] = values.map(v => Math.round(Number(v) * 100));
  const approved = claimed - accepted;
  const tax = Math.round(approved * 15 / 100);
  if (retained || !paid || tax <= 0 || balance !== tax || approved - paid !== tax) return null;
  return { approved: approved / 100, paid: paid / 100, tax: tax / 100 };
}

export async function render(main, ctx) {
  if(ctx.arg?.endsWith('/constancia')) { const report=await import('./delivery-report.js'); return report.render(main,ctx); }
  ensureSubmissionQualityStyles();
  const id = ctx.arg;
  paint(main, html`<div id="sub">${loadingView(6)}</div>`);
  const box = $('#sub', main);
  let S = {};
  let pendingInvoice = null; // conserva fecha y notas si se abre el registro de e-CF

  async function load() {
    const sub = await getSubmission(id);
    if (!sub) return null;
    const qualitySources = {};
    const read = async (key, fetcher, fallback, valid = () => true) => {
      try {
        const value = await fetcher();
        if (!valid(value)) throw new Error('La respuesta no incluye una comprobación válida.');
        qualitySources[key] = { state: 'checked' }; return value;
      } catch (err) {
        qualitySources[key] = { state: 'unavailable', error: friendlyError(err) }; return fallback;
      }
    };
    const skip = (key, fallback) => { qualitySources[key] = { state: 'not_applicable' }; return fallback; };
    const [lines, lineCk, reqs, docs, trans, hist, val, types, org] = await Promise.all([
      listLines(id), read('lineChecklist', () => lineChecklist(id), [], Array.isArray), requirements(), read('docs', () => listDocuments({ submissionId: id }), [], Array.isArray), transitionsFrom(sub.status),
      statusHistory(id), read('validation', () => validateSubmission(id, false), { items: [], passed: null, total: null, critical_ok: false }, (v) => v && Array.isArray(v.items) && typeof v.critical_ok === 'boolean'), documentTypes(),
      isStaff(ctx.role) ? organizationContact(sub.organization_id).catch(() => null) : Promise.resolve(null)
    ]);
    const checks = await read('checks', () => lineChecks(lines.map((l) => l.id)), [], Array.isArray);
    const [glosas, pays] = sub.submitted_on
      ? await Promise.all([read('glosas', () => listGlosas({ group: 'todas', submissionId: id, size: 50 }).then((r) => r.data), [], Array.isArray), read('pays', () => submissionPayments(id), [], Array.isArray)])
      : [skip('glosas', []), skip('pays', [])];
    const [fiscal, fcheck, dist, delivery, family, money_, duplicates] = await Promise.all([
      read('fiscal', () => getFiscal(id), null), read('fiscalCheck', () => fiscalCheck(id), null, (v) => v && typeof v.registered === 'boolean' && Object.hasOwn(v, 'ok') && (typeof v.ok === 'boolean' || v.ok === null)),
      sub.submitted_on && can('claims.money', ctx.role) ? read('distribution', () => submissionLineAllocations(id), [], Array.isArray) : skip('distribution', []),
      read('delivery', () => getDelivery(id), null), submissionFamily(id).catch(() => null),
      sub.submitted_on && can('claims.money', ctx.role) ? read('claimMoney', () => submissionClaimMoney(id), [], Array.isArray) : skip('claimMoney', []),
      read('duplicates', () => claimDuplicateCandidates(null, id), [], Array.isArray)
    ]);
    const names = await profileNames([...hist.map((h) => h.changed_by), ...docs.map((d) => d.uploaded_by), fiscal?.fiscal_exception_by].filter(Boolean)).catch(() => ({}));
    return { sub, lines, lineCk, reqs, docs, trans, hist, val, types, org, checks, names, glosas, pays, fiscal, fcheck, dist, delivery, family, money_, duplicates, qualitySources, qualityCheckedAt: new Date().toISOString() };
  }

  async function refresh() {
    try {
      const data = await load();
      if (!data) { paint(box, emptyView('Radicación no encontrada', 'No existe o tu rol no tiene acceso.', html`<a class="btn" href="#/radicaciones">Volver</a>`)); return; }
      S = data; draw();
    } catch (err) { console.error(err); paint(box, errorView(err, 'rs')); box.querySelector('[data-retry]')?.addEventListener('click', refresh); }
  }

  function uniqueDuplicates(rows = []) {
    const seen = new Set();
    return rows.filter((d) => {
      const k = [d.line_id, d.other_line_id].sort().join(':');
      if (seen.has(k)) return false;
      seen.add(k); return true;
    });
  }

  function duplicateCard(rows = []) {
    if (S.qualitySources?.duplicates?.state === 'unavailable') return html`<div class="card" id="duplicateCard"><h2>Filtro de duplicados</h2><p class="note warn">No comprobado: no se pudo consultar la coincidencia de reclamaciones. No equivale a «Sin coincidencias».</p><button type="button" class="btn" data-quality-refresh>Reintentar comprobación</button></div>`;
    const dups = uniqueDuplicates(rows);
    if (!dups.length) return html`<div class="card" id="duplicateCard"><h2>Filtro de duplicados</h2><p class="small"><span class="pill ok">Sin coincidencias</span> No se detectaron reclamaciones con NSS y fecha de servicio coincidentes.</p></div>`;
    const blockers = dups.filter((d) => d.blocks_radicacion);
    return html`<div class="card" id="duplicateCard">
      <div class="page-head"><div class="t"><h2>Filtro de duplicados · ${dups.length}</h2>
        <p>SOFA compara NSS, fecha de servicio, fecha de autorización, número de autorización y servicio antes de radicar.</p></div>
        <span class="pill ${blockers.length ? 'bad' : 'ok'}">${blockers.length ? `${blockers.length} bloquean radicación` : 'Revisados / no bloqueantes'}</span>
      </div>
      <div class="list">${dups.map((d) => html`<div class="li" style="align-items:flex-start">
        <span class="pill ${d.blocks_radicacion ? 'bad' : d.review_decision ? 'ok' : 'warn'}">${d.risk}</span>
        <div class="b">
          <div class="t1"><a href="#/reclamaciones/${d.line_id}">${d.folio || 'Reclamación'}</a> ↔ <a href="#/reclamaciones/${d.other_line_id}">${d.other_folio || 'Posible duplicado'}</a></div>
          <div class="t2">${d.patient_name} · NSS ${d.member_number} · ${date(d.service_date)}${d.authorization_date ? ` · Fecha auth. ${date(d.authorization_date)}` : ''}</div>
          <div class="small"><b>Coincide:</b> ${(d.matched_fields || []).join(' · ')}</div>
          <div class="small"><b>Próximo paso:</b> ${d.blocks_radicacion ? 'La revisión está registrada o pendiente, pero el bloqueo continúa. Abre la reclamación para corregir datos o solicita una gestión de exclusión.' : 'Consulta los datos y la decisión registrada; esta comprobación no presenta bloqueo para el par.'}</div>
          ${d.review_decision ? html`<div class="small"><b>Decisión registrada:</b> ${DUP_REVIEW_LABELS[d.review_decision] || d.review_decision}</div>` : ''}
          ${d.resolution_request_status === 'pendiente' ? html`<span class="pill warn">Exclusión solicitada · pendiente de gestión</span>` : ''}
          <div class="toolbar" style="margin-top:6px"><button class="btn sm primary" data-dup-resolve="${d.line_id}" data-dup-other="${d.other_line_id}">Gestionar coincidencia</button><button class="btn sm" data-dup-review="${d.line_id}" data-dup-other="${d.other_line_id}">Revisar coincidencia</button></div>
        </div>
      </div>`)}</div>
    </div>`;
  }

  async function reviewDuplicate(lineA, lineB) {
    const d = uniqueDuplicates(S.duplicates || []).find((x) => [x.line_id,x.other_line_id].includes(lineA) && [x.line_id,x.other_line_id].includes(lineB));
    if (!d) return;
    const { formDialog } = await import('../utils/ui.js');
    const ok = await formDialog({
      title: 'Registrar revisión de coincidencia', submitLabel: 'Guardar decisión', wide: true,
      body: html`<div class="note ${d.blocks_radicacion ? 'bad' : 'warn'}"><b>${(d.matched_fields || []).join(' · ')}</b><p>Registrar esta revisión no corrige, excluye ni elimina reclamaciones. Consulta el bloqueo actualizado después de guardar.</p></div>
        <div class="form-grid">
          <div class="field"><label for="sdup_dec">Decisión *</label><select id="sdup_dec" name="decision">
            <option value="">Seleccione…</option>
            <option value="ambas_validas">Ambas reclamaciones son válidas</option>
            <option value="duplicado_confirmado">Duplicado confirmado</option>
            <option value="dato_corregido">Dato corregido</option>
            <option value="no_duplicado">No es duplicado</option>
          </select></div>
          <div class="field" style="grid-column:1/-1"><label for="sdup_reason">Justificación *</label><textarea id="sdup_reason" name="reason" rows="3" maxlength="500"></textarea></div>
        </div>`,
      onSubmit: async (data, form) => {
        if (!data.decision) { fieldError(form.elements.decision, 'Seleccione una decisión.'); return false; }
        if (String(data.reason || '').trim().length < 5) { fieldError(form.elements.reason, 'Explique la decisión.'); return false; }
        await reviewClaimDuplicate(lineA, lineB, data.decision, data.reason.trim());
        return true;
      }
    });
    if (ok) { toast('Revisión registrada. Consulta el bloqueo actualizado; las reclamaciones no se modificaron.', 'warn'); await refresh(); }
  }

  function draw() {
    const { sub, lines, lineCk, docs, trans, hist, val, types, org, names, glosas, pays, fiscal, fcheck, dist, family, money_, duplicates = [] } = S;
    const canGlosa = S.qualitySources?.glosas?.state !== 'unavailable' && can('glosas.edit', ctx.role) && !!sub.submitted_on && !['cerrada', 'rechazada'].includes(sub.status);
    const canPay = S.qualitySources?.pays?.state !== 'unavailable' && can('payments.create', ctx.role) && Number(sub.balance) > 0 && ['radicada', 'en_auditoria_ars'].includes(sub.status);
    ctx.setTitle(sub.folio);
    const role = ctx.role;
    const editable = EDITABLE.includes(sub.status) && can('subs.edit', role) && (role !== 'client' || sub.status === 'borrador');
    const moves = trans.filter((t) => t.allowed_roles.includes(role));
    const [lbl, cls] = subStatus(sub.display_status);
    const ckMap = Object.fromEntries(lineCk.map((c) => [c.service_line_id, c]));
    const lineName = Object.fromEntries(lines.map((l) => [l.id, l.patient_name]));
    const total = lines.reduce((t, l) => t + Number(l.amount), 0);
    const validationUnknown = S.qualitySources?.validation?.state === 'unavailable';
    const documentsUnknown = ['lineChecklist', 'checks', 'docs'].some((key) => S.qualitySources?.[key]?.state === 'unavailable') || lines.some((line) => !lineCk.some((check) => check.service_line_id === line.id));
    const codeLbl = CODE_STATUS[sub.provider_code_status || 'sin_codigo'][0];
    const dl = daysTo(sub.payment_deadline);
    const moveLabel = (to) => (role === 'client' && to === 'recibida' ? 'Enviar a SOFA' : TRANSITION_LABELS[to] || to);

    paint(box, html`
    <div class="page-head"><div class="t"><p><a href="#/radicaciones">← Radicaciones</a></p>
      <h2><span class="mono">${sub.folio}</span> <span class="pill ${cls}">${lbl}</span></h2>
      <p>${isStaff(role) ? `${sub.client_name} · ` : ''}${sub.provider_name} · ${sub.ars_name} · ${period(sub.period)}${sub.sequence > 1 && !family?.self?.is_complementary ? ` · secuencia #${sub.sequence}` : ''}</p>
      ${family?.self?.parent ? html`<p class="small"><span class="pill warn">Radicación complementaria</span> de <a class="mono" href="#/radicaciones/${family.self.parent.id}">${family.self.parent.folio}</a> (reclamaciones devueltas reenviadas)</p>` : ''}
      ${family?.children?.length ? html`<p class="small">Complementarias: ${family.children.map((c, i) => html`${i ? ', ' : ''}<a class="mono" href="#/radicaciones/${c.id}">${c.folio}</a>`)}</p>` : ''}</div>
      <div class="toolbar" style="margin:0">
        ${moves.map((t) => html`<button class="btn ${['lista_para_radicar', 'radicada', 'recibida'].includes(t.to_code) ? 'primary' : ''}" data-to="${t.to_code}">${moveLabel(t.to_code)}</button>`)}
        ${org ? (waLink(org.whatsapp) ? html`<a class="btn" id="wa" target="_blank" rel="noopener" href="${waLink(org.whatsapp, waMessage())}">Pedir faltantes por WhatsApp</a>` : html`<button class="btn" disabled title="El cliente no tiene WhatsApp registrado">WhatsApp</button>`) : ''}
        ${sub.status === 'lista_para_radicar' && can('submissions.send', role) ? html`<button class="btn ${S.delivery?.sent_on ? '' : 'primary'}" id="sendBtn">${S.delivery?.sent_on ? 'Corregir envío' : 'Marcar enviada a la ARS'}</button>` : ''}
        ${canPay ? html`<button class="btn primary" id="payBtn">Registrar pago</button>` : ''}
        ${canGlosa ? html`<button class="btn" id="glosaBtn">Registrar glosa</button>` : ''}
        <button class="btn" id="csv">Exportar CSV</button>
        <a class="btn primary" href="#/radicaciones/${id}/constancia">Constancia de entrega / PDF</a>
        ${sub.status === 'borrador' && can('subs.delete', role) ? html`<button class="btn danger" id="del">Eliminar</button>` : ''}
      </div></div>
    ${sub.provider_code_status !== 'codificado' ? html`<div class="note warn">Código del prestador en ${sub.ars_name}: <b>${codeLbl}</b>. Sin código asignado, la ARS no paga. Regístralo en la ficha del cliente.</div>` : ''}
    ${role === 'client' && sub.status === 'borrador' ? html`<div class="note">Agrega los servicios del mes y sus documentos. Cuando termines, pulsa <b>Enviar a SOFA</b>: el equipo la revisará y la radicará ante la ARS.</div>` : ''}

    ${submissionQualityPanel(S, role)}
    <div style="margin-bottom:14px">${duplicateCard(duplicates)}</div>
    <div class="grid two">
      <div class="card" id="invoice-data"><h2>Factura y radicación</h2>
        ${editable ? html`<form id="ff" novalidate class="form-grid">
            <div class="field"><label for="ncf">NCF de la factura</label><input id="ncf" name="ncf" value="${sub.ncf || ''}" placeholder="B0100000125" maxlength="13" autocomplete="off"><span class="hint">NCF ordinario: B + 10 dígitos. El electrónico E31 se registra con «Registrar e-CF».</span>${['super_admin','admin'].includes(role)&&fiscal?html`<button type="button" class="btn sm" data-register-ecf>Registrar o actualizar e-CF</button>`:html`<span class="hint">El e-CF lo registra Administración de SOFA.</span>`}</div>
            <div class="field"><label for="invd">Fecha de la factura</label><input id="invd" name="invoice_date" type="date" value="${pendingInvoice?.invoice_date ?? sub.invoice_date ?? ''}" max="${todayISO()}"></div>
            <div class="field" style="grid-column:1/-1"><label for="nts">Notas</label><input id="nts" name="notes" value="${pendingInvoice?.notes ?? sub.notes ?? ''}" maxlength="300"></div>
            <div><button class="btn" type="submit">Guardar factura</button></div></form>`
          : kv([['NCF', sub.ncf ? html`<span class="mono">${sub.ncf}</span>` : ''], ['Fecha de la factura', date(sub.invoice_date)], ['Notas', sub.notes]])}
        ${kv([['Radicada', sub.submitted_on ? date(sub.submitted_on) : ''], ['Recepción ARS', sub.ars_receipt_number ? html`<span class="mono">${sub.ars_receipt_number}</span>` : ''],
              ['Límite de pago', sub.payment_deadline ? html`${date(sub.payment_deadline)} <span class="small ${dl < 0 ? '' : 'muted'}" style="${dl < 0 ? 'color:var(--bad);font-weight:600' : ''}">(${dl < 0 ? `vencido hace ${-dl} días` : `faltan ${dl} días`})</span>` : '']])}
      </div>
      <div class="card" id="submission-validation"><h2>Validación prefacturación · ${validationUnknown ? 'No comprobada' : `${val.passed} de ${val.total}`}</h2>
        ${validationUnknown ? html`<p class="note warn">No se pudo consultar la validación. Vuelve a comprobar; no se interpreta como aprobada.</p>` : ''}
        <div class="list">${val.items.map((i) => html`<div class="li"><span aria-hidden="true" style="font-weight:700;color:${i.ok ? 'var(--ok)' : i.critical ? 'var(--bad)' : 'var(--warn)'}">${i.ok ? '✓' : i.critical ? '✕' : '!'}</span>
          <div class="b"><div class="t1" style="font-weight:500">${i.label}</div>${!i.ok && i.n > 1 ? html`<div class="t2">${i.ok_count} de ${i.n} servicios cumplen</div>` : ''}</div><span class="sr-only">${i.ok ? 'Aprobada' : 'Pendiente'}</span></div>`)}</div>
        ${documentsUnknown ? html`<p class="note warn">Expediente documental no comprobado. La cobertura anterior no confirma el estado actual.</p>` : html`<div class="small" style="margin-top:10px">Expediente <b>${sub.docs_pct}% completo</b> · ${num(sub.complete_lines)} de ${num(sub.lines)} servicios con todos sus documentos</div>
        <div style="height:10px;background:var(--surface-2);border-radius:6px;overflow:hidden;margin-top:6px"><div style="height:100%;width:${Math.min(100, sub.docs_pct)}%;background:var(--ok)"></div></div>`}
        ${!val.critical_ok && EDITABLE.includes(sub.status) ? html`<div class="note warn" style="margin-top:10px">No puede pasar a "Lista para radicar" hasta resolver las validaciones marcadas con ✕, salvo excepción autorizada por un administrador.</div>` : ''}
      </div>
    </div>

    ${S.delivery?.sent_on && !sub.submitted_on ? html`<div class="note info" style="margin-top:14px"><b>Enviada a la ARS</b> el ${date(S.delivery.sent_on)} · ${S.delivery.sent_via}${S.delivery.sent_tracking ? ` · guía ${S.delivery.sent_tracking}` : ''}${S.delivery.sent_evidence_id ? ' · con evidencia' : ''}.
      Las reclamaciones están en poder del mensajero o del portal. Cuando llegue el acuse de la ARS, pulse <b>Radicar</b> con el número de recepción.</div>` : ''}
    ${S.qualitySources?.fiscal?.state === 'unavailable' ? html`<div class="card" id="fisc"><h2>Factura fiscal · No comprobada</h2><p class="note warn">No se pudieron consultar los datos fiscales. Vuelve a comprobar antes de registrar cambios.</p></div>` : fiscal ? fiscalCard(sub, fiscal, fcheck, names, role, docs, S.qualitySources?.fiscalCheck?.state === 'unavailable') : html`<div class="card" id="fisc"><h2>Factura fiscal</h2><p class="small muted">La consulta no devolvió una ficha fiscal para este lote.</p></div>`}

    ${sub.submitted_on ? html`<div class="grid kpis" style="margin-top:14px">
      <div class="kpi"><div class="l">Radicado</div><div class="v">${money(sub.claimed)}</div></div>
      <div class="kpi"><div class="l">Pagado</div><div class="v">${money(sub.paid)}</div></div>
      <div class="kpi"><div class="l">Glosado</div><div class="v">${money(sub.glosado)}</div><div class="h">${money(sub.glosa_in_dispute)} en disputa</div></div>
      ${Number(sub.legal_retention) > 0
        ? html`<div class="kpi"><div class="l">Retención de ley</div><div class="v">${money(sub.legal_retention)}</div><div class="h">ISR 15 % · DGII · no es saldo del cliente</div></div>`
        : ''}
      <div class="kpi"><div class="l">Saldo</div><div class="v">${money(sub.balance)}</div><div class="h">${sub.age_days} días desde la radicación</div></div></div>
    ${Number(sub.legal_retention) > 0 ? html`<p class="note info" style="margin-top:10px"><b>Retención de ley registrada.</b> La retención de ${money(sub.legal_retention)} ya está descontada del saldo de esta radicación.${sub.legal_retention_notes ? html` <span class="small muted">· ${sub.legal_retention_notes}</span>` : ''}</p>` : ''}
    ${retentionQuote(sub, ctx) ? html`<div style="margin-top:8px"><button class="btn sm" id="retentionBtn" title="Marcar el saldo pendiente como retención de ley (ISR) de la ARS gubernamental">Registrar retención de ley</button></div>` : ''}
    <div class="grid two" style="margin-top:14px">
      <div class="card"><h2>Glosas · ${S.qualitySources?.glosas?.state === 'unavailable' ? 'No comprobadas' : num(glosas.length)}</h2>${S.qualitySources?.glosas?.state === 'unavailable' ? html`<p class="note warn">No comprobado: no se pudieron consultar las glosas.</p>` : glosas.length ? html`<div class="list">${glosas.map((g) => { const [gl, gc] = glosaStatus(g.status); return html`<div class="li"><div class="b"><div class="t1"><a href="#/glosas/${g.id}">${money(g.amount)} · ${g.main_reason || 'Glosa'}</a></div><div class="t2">Notificada ${date(g.notified_on)} · ${num(g.items)} servicios${g.in_dispute > 0 ? ` · ${money(g.in_dispute)} en disputa` : ''}</div></div><span class="pill ${gc}">${gl}</span></div>`; })}</div>` : html`<p class="small muted">Sin glosas.</p>`}</div>
      <div class="card"><h2>Pagos aplicados · ${S.qualitySources?.pays?.state === 'unavailable' ? 'No comprobados' : num(pays.length)}</h2>${S.qualitySources?.pays?.state === 'unavailable' ? html`<p class="note warn">No comprobado: no se pudieron consultar los pagos aplicados. No equivale a saldo sin pagos.</p>` : pays.length ? html`<div class="list">${pays.map((a) => html`<div class="li"><div class="b"><div class="t1">${money(a.amount)}</div><div class="t2">${date(a.payments?.paid_on)} · <span class="mono">${a.payments?.reference}</span></div></div></div>`)}</div>` : html`<p class="small muted">Sin pagos todavía.</p>`}</div>
    </div>
    ${S.qualitySources?.distribution?.state === 'unavailable' ? html`<div class="card"><h2>Reparto del pago · No comprobado</h2><p class="note warn">No se pudo consultar la distribución por reclamación.</p></div>` : dist?.length ? distributionCard(dist, lines, role) : ''}
    ${S.qualitySources?.claimMoney?.state === 'unavailable' ? html`<div class="card"><h2>Aprobado y pagado · No comprobado</h2><p class="note warn">No se pudieron consultar los importes por reclamación.</p></div>` : money_?.length ? approvedPaidCard(money_, sub) : ''}` : ''}

    <div class="card" id="submission-lines" style="margin-top:14px"><h2>Servicios del período · ${num(lines.length)} · ${money(total)}</h2>
      ${editable ? html`<div class="toolbar"><button class="btn primary" id="addLine">+ Agregar servicio</button><button class="btn" id="import">Carga masiva</button></div>` : ''}
      ${lines.length ? html`<div class="table-wrap"><table class="t cards"><thead><tr><th>Reclamación</th><th>Afiliado</th><th>NSS</th><th>Autorización</th><th>Concepto</th><th class="n">Cant.</th><th class="n">Unitario</th><th class="n">Total</th><th>Documentos</th>${editable ? html`<th></th>` : ''}</tr></thead>
        <tbody>${lines.map((l) => {
          const ck = ckMap[l.id] || { pct: 0, required: 0 };
          const over = l.tariff_amount != null && Math.abs(Number(l.unit_amount) - Number(l.tariff_amount)) > 0.005;
          return html`<tr>
            <td data-l="Fecha">${l.claim_folio ? html`<a href="#/reclamaciones/${l.id}" class="mono">${l.claim_folio}</a><div><span class="pill ${claimStatus(l.claim_status)[1]}">${claimStatus(l.claim_status)[0]}</span></div>` : ''}<div class="small">${date(l.service_date)}</div></td>
            <td data-l="Afiliado">${l.patient_name}${l.patient_doc ? html`<div class="small muted mono">${l.patient_doc}</div>` : ''}</td>
            <td data-l="NSS" class="mono">${l.member_number || html`<span class="pill bad">Falta</span>`}</td>
            <td data-l="Autorización" class="mono">${l.authorization_number || html`<span class="pill bad">Falta</span>`}</td>
            <td data-l="Concepto">${l.procedures?.description}<div class="small muted">${l.procedures?.internal_code}</div></td>
            <td data-l="Cant." class="n">${num(l.quantity)}</td>
            <td data-l="Unitario" class="n">${money(l.unit_amount)}${l.tariff_amount == null ? html`<div><span class="pill ${l.contracted === false ? 'bad' : 'warn'}">${l.contracted === false ? 'No contratado' : 'Sin tarifa'}</span></div>` : over ? html`<div><span class="pill bad">Contrato ${money(l.tariff_amount)}</span></div>` : ''}</td>
            <td data-l="Total" class="n"><b>${money(l.amount)}</b></td>
            <td data-l="Documentos"><button class="btn sm" data-ck="${l.id}" ${documentsUnknown ? raw('disabled') : ''}><span class="pill ${documentsUnknown ? 'warn' : ck.pct >= 100 ? 'ok' : ck.pct > 0 ? 'warn' : 'bad'}">${documentsUnknown ? 'No comprobado' : ck.required ? `${ck.pct}%` : 'N/A'}</span></button></td>
            ${editable ? html`<td data-l=""><button class="btn sm" data-edit="${l.id}">Editar</button> <button class="btn sm danger" data-rm="${l.id}" aria-label="Eliminar servicio de ${l.patient_name}">✕</button></td>` : ''}</tr>`;
        })}</tbody></table></div>` : emptyView('Sin servicios', editable ? 'Agrega el primer servicio o usa la carga masiva para pegar las filas desde Excel.' : 'Esta radicación no tiene servicios.')}
    </div>

    <div class="grid two" style="margin-top:14px">
      <div class="card" id="submission-documents"><h2>Expediente digital · ${S.qualitySources?.docs?.state === 'unavailable' ? 'No comprobado' : num(docs.length)}</h2><p class="sub">Documentos privados: se abren con un enlace temporal de 5 minutos.</p>
        ${can('docs.upload', role) ? html`<form id="fu" novalidate class="form-grid">
          <div class="field"><label for="dtype">Tipo de documento</label><select id="dtype" name="type">${types.map((t) => opt(t.code, t.name, 'factura_ncf'))}</select></div>
          <div class="field"><label for="dline">Servicio</label><select id="dline" name="line"><option value="">Toda la radicación</option>${lines.map((l) => opt(l.id, `${date(l.service_date)} · ${l.patient_name}`))}</select></div>
          <div class="field" style="grid-column:1/-1"><label for="dfile">Archivo (PDF, JPG, PNG o WEBP, hasta 10 MB)</label><input id="dfile" name="file" type="file" accept="application/pdf,image/jpeg,image/png,image/webp"></div>
          <div><button class="btn primary" type="submit">Subir documento</button></div></form>` : ''}
        <div id="docLink"></div>
        ${docs.length ? html`<div class="list">${docs.map((d) => html`<div class="li"><div class="b"><div class="t1">${d.file_name}</div>
            <div class="t2">${d.document_types?.name || 'Sin tipo'}${d.service_line_id ? ` · ${lineName[d.service_line_id] || 'servicio'}` : ' · toda la radicación'} · ${sizeLabel(d.size_bytes)} · ${dateTime(d.uploaded_at)}${names[d.uploaded_by] ? ` · ${names[d.uploaded_by]}` : ''}</div></div>
            <button class="btn sm" data-open="${d.id}">Abrir</button>${can('docs.delete', role) ? html` <button class="btn sm danger" data-drm="${d.id}" aria-label="Eliminar ${d.file_name}">✕</button>` : ''}</div>`)}</div>`
          : S.qualitySources?.docs?.state === 'unavailable' ? html`<p class="note warn">No se pudo consultar el expediente; no se interpreta como ausencia de documentos.</p>` : html`<p class="small muted">Aún no hay documentos.</p>`}
      </div>
      <div class="card"><h2>Historial</h2>
        <div class="list">${hist.map((h) => html`<div class="li"><div class="b"><div class="t1" style="font-weight:500">${h.from_status ? `${subStatus(h.from_status)[0]} → ` : ''}${subStatus(h.to_status)[0]}${h.is_override ? html` <span class="pill warn">Excepción</span>` : ''}</div>
          <div class="t2">${dateTime(h.changed_at)}${names[h.changed_by] ? ` · ${names[h.changed_by]}` : ''}${h.comment ? ` · ${h.comment}` : ''}</div></div></div>`)}</div>
      </div>
    </div>`);
    bind(editable);
  }

  function waMessage() {
    const { sub, lines, lineCk } = S;
    const missing = S.val.items.filter((i) => !i.ok).map((i) => `• ${i.label}${i.n > 1 ? ` (${i.n - i.ok_count} servicios)` : ''}`);
    const noDocs = lines.filter((l) => (lineCk.find((c) => c.service_line_id === l.id)?.pct ?? 100) < 100).length;
    return `Saludos. Para radicar la cuenta ${sub.folio} de ${sub.ars_name} (${period(sub.period)}) necesitamos completar:\n${missing.join('\n') || '• Revisión final'}${noDocs ? `\nHay ${noDocs} servicio(s) con documentos pendientes.` : ''}\nPuede enviarlos por aquí mismo. Gracias. — SOFA`;
  }

  function exportCsv() {
    const { sub, lines } = S;
    const head = ['Folio', 'Prestador', 'ARS', 'Período', 'Fecha', 'Afiliado', 'Cédula', 'NSS', 'Autorización', 'Código', 'Concepto', 'Cantidad', 'Unitario', 'Total', 'Tarifa'];
    const rows = lines.map((l) => [sub.folio, sub.provider_name, sub.ars_name, sub.period.slice(0, 7), l.service_date, l.patient_name, l.patient_doc, l.member_number, l.authorization_number,
      l.procedures?.internal_code, l.procedures?.description, l.quantity, l.unit_amount, l.amount, l.tariff_amount]);
    // 4.7.0 (SEG-30): el desglose lleva cédula y NSS; se exporta con protección contra fórmulas y queda registrado
    downloadCsv(`${sub.folio}-desglose.csv`, head, rows);
  }

  async function doMove(to) {
    const { sub, trans } = S;
    const opts = {};
    try {
      if (['lista_para_radicar', 'radicada'].includes(to) && ['validation', 'duplicates', 'lineChecklist', 'checks', 'docs', 'fiscal', 'fiscalCheck'].some((key) => S.qualitySources?.[key]?.state === 'unavailable')) { toast('Hay comprobaciones no disponibles. Usa «Volver a comprobar» antes de avanzar.', 'bad'); $('#submission-quality', box)?.scrollIntoView({ behavior: 'smooth', block: 'start' }); return; }
      if (to === 'radicada') {
        const fc = await fiscalCheck(id);
        if (!fc.registered) { toast('Registre la factura fiscal del contador (número, NCF y monto) antes de radicar.', 'bad'); document.getElementById('fisc')?.scrollIntoView({ behavior: 'smooth' }); return; }
        if (!fc.ok) { toast(`El total de reclamaciones (${money(fc.total)}) no coincide con la factura fiscal (${money(fc.fiscal_amount)}). Corrija o solicite la excepción.`, 'bad'); document.getElementById('fisc')?.scrollIntoView({ behavior: 'smooth' }); return; }
        const r = await radicarDialog(sub, { docs: S.docs, fiscal: fc }); if (!r) return; Object.assign(opts, r);
      }
      if (to === 'rechazada' || to === 'cerrada') {
        const r = await commentDialog(to === 'rechazada' ? 'Rechazada por la ARS' : 'Cerrar radicación', to === 'rechazada'); if (!r) return; opts.comment = r.comment;
      }
      if (['lista_para_radicar','radicada'].includes(to)) {
        const ds = await claimDuplicateCandidates(null, id);
        S.duplicates = ds;
        const blockers = uniqueDuplicates(ds).filter((d) => d.blocks_radicacion);
        if (blockers.length) {
          draw();
          toast(`Hay ${blockers.length} posible(s) duplicado(s) de alto riesgo relacionados con este lote. Revise las coincidencias mostradas antes de radicar.`, 'bad');
          document.getElementById('duplicateCard')?.scrollIntoView({ behavior: 'smooth', block: 'center' });
          return;
        }
      }
      if (trans.find((t) => t.to_code === to)?.requires_validation) {
        const v = await validateSubmission(id, false);
        if (!v.critical_ok) {
          if (!['super_admin', 'admin'].includes(ctx.role)) { toast(`Hay validaciones críticas pendientes (${v.passed} de ${v.total}). Corrígelas o pide a un administrador que autorice la excepción.`, 'bad'); return; }
          const reason = await overrideDialog(v.items.filter((i) => !i.ok && i.critical)); if (!reason) return; opts.override = reason;
        }
      }
      await changeStatus(id, to, opts);
      toast(`Estado actualizado: ${subStatus(to)[0]}`, 'ok');
      await refresh();
    } catch (err) { toast(friendlyError(err), 'bad'); }
  }

  function bind(editable) {
    const card = $('#approved-paid', box);
    card?.addEventListener('click', event => {
      const toggle = event.target.closest('[data-claim-detail]');
      if (toggle) {
        const expanded = toggle.closest('tr').classList.toggle('claim-expanded');
        toggle.setAttribute('aria-expanded', String(expanded));
        toggle.textContent = expanded ? 'Ocultar' : 'Detalle';
      }
      const filter = event.target.closest('[data-claim-filter]');
      if (!filter) return;
      card.classList.toggle('due-only', filter.dataset.claimFilter === 'due');
      card.querySelectorAll('[data-claim-filter]').forEach(button =>
        button.setAttribute('aria-pressed', String(button === filter)));
    });
    box.querySelectorAll('[data-quality-refresh]').forEach((button) => button.addEventListener('click', () => busy(button, async () => {
      const forms = ['ff', 'fiscForm', 'fu'].map((formId) => document.getElementById(formId)).filter(Boolean);
      try {
        const data = await load(); if (!data) throw new Error('Lote no disponible.');
        S = data; draw();
        forms.forEach((form) => { const replacement = document.getElementById(form.id); if (replacement) replacement.replaceWith(form); });
        const errors = Object.values(S.qualitySources).filter((source) => source.state === 'unavailable').length;
        toast(errors ? 'La consulta terminó con comprobaciones no disponibles. Revisa el control de calidad.' : 'Comprobaciones actualizadas. Los campos en edición se conservaron.', errors ? 'warn' : 'ok');
      } catch (error) { toast(friendlyError(error), 'bad'); }
    })));
    box.querySelectorAll('[data-quality-target]').forEach((button) => button.addEventListener('click', () => {
      if (button.dataset.qualityTarget === 'submission-quality') { $('[data-quality-refresh]', box)?.click(); return; }
      document.getElementById(button.dataset.qualityTarget)?.scrollIntoView({ behavior: 'smooth', block: 'center' });
    }));
    $('[data-invoice-focus]',box)?.addEventListener('click',()=>{ $('#invoice-data',box)?.scrollIntoView({behavior:'smooth',block:'center'}); $('#ncf',box)?.focus({preventScroll:true}); });
    $('[data-register-ecf]',box)?.addEventListener('click',()=>$('#ecfBtn',box)?.click());
    box.querySelectorAll('[data-to]').forEach((b) => b.addEventListener('click', () => busy(b, () => doMove(b.dataset.to))));
    box.querySelectorAll('[data-dup-resolve]').forEach((button) => button.addEventListener('click', () => busy(button, async () => {
      const d = uniqueDuplicates(S.duplicates || []).find((x) => [x.line_id, x.other_line_id].includes(button.dataset.dupResolve) && [x.line_id, x.other_line_id].includes(button.dataset.dupOther));
      if (!d) throw new Error('La coincidencia ya no está disponible. Actualiza el lote.');
      const { resolveDuplicateDialog } = await import('./duplicate-resolution.js');
      await resolveDuplicateDialog(d, { role: ctx.role, viewAs: ctx.viewAs, onRefresh: async () => { S = await load(); if (!S) throw new Error('Lote no disponible.'); draw(); } });
    }).catch((e) => toast(friendlyError(e), 'bad'))));
    box.querySelectorAll('[data-dup-review]').forEach((b) => b.addEventListener('click', () => reviewDuplicate(b.dataset.dupReview, b.dataset.dupOther).catch((e) => toast(friendlyError(e), 'bad'))));
    $('#csv', box)?.addEventListener('click', exportCsv);
    $('#fiscForm', box)?.addEventListener('submit', async (e) => {
      e.preventDefault(); const f = e.target;
      if (f.fiscal_amount.value && !(Number(f.fiscal_amount.value) > 0)) { fieldError(f.fiscal_amount, 'Debe ser mayor que cero'); return; }
      await busy(e.submitter, async () => {
        try {
          await saveFiscal(id, { number: f.fiscal_invoice_number.value.trim(), amount: f.fiscal_amount.value, accountant: f.accountant_name.value.trim(), requestedOn: f.fiscal_requested_on.value, receivedOn: f.fiscal_received_on.value, documentId: f.fiscal_document_id.value });
          toast('Factura fiscal guardada', 'ok'); await refresh();
        } catch (err) { toast(friendlyError(err), 'bad'); }
      });
    });
    $('#ecfBtn', box)?.addEventListener('click', async () => {   // 1.7 · B4
      const invoiceForm=$('#ff',box);
      if(invoiceForm) pendingInvoice={invoice_date:invoiceForm.invoice_date.value,notes:invoiceForm.notes.value};
      const { formDialog, opt: o2 } = await import('../utils/ui.js'); const { setSubmissionEcf, getFiscal: gf, ncfDuplicates, annulSubmission } = await import('../services/claims.js');
      const cur = await gf(id).catch(() => ({}));
      const proposedNcf=/^E/i.test(invoiceForm?.ncf.value || '')?invoiceForm.ncf.value.trim().toUpperCase():cur.ncf;
      // 5.49 · Lookup de duplicados: muestra qué otro(s) lote(s) del cliente ya tienen ese NCF,
      // en lugar de solo decir "ya está usado" al guardar. El backend limita a 10 resultados.
      // 5.60 · Además ofrece anular la radicación conflictiva (si su estado lo permite),
      // para que el usuario resuelva el duplicado desde el mismo diálogo. Server-side valida
      // rol, transición y motivo (mínimo reforzado si parte de 'radicada').
      const ANNULABLE_PRE = new Set(['borrador', 'recibida', 'en_depuracion', 'pendiente_documentos', 'lista_para_radicar']);
      const ANNULABLE_RAD = 'radicada';
      const renderDups = (box, dups, onAnnulled) => {
        if (!dups || !dups.length) { paint(box, html``); return; }
        paint(box, html`<div class="note bad" style="margin-top:12px" role="alert">
          <b>Este e-NCF ya está en otro lote del cliente:</b>
          <ul style="margin:8px 0 0;padding-left:18px">
            ${dups.map((d) => {
              const canAnnulPre = ANNULABLE_PRE.has(d.status);
              const canAnnulRad = d.status === ANNULABLE_RAD;
              const canAnnul = canAnnulPre || canAnnulRad;
              return html`<li style="margin:6px 0">
                <a href="#/radicaciones/${d.id}" target="_blank" rel="noopener"><b class="mono">${d.folio}</b></a>
                · ${d.ars_name || 'Sin ARS'}
                · <span class="pill">${d.status_label || d.status}</span>
                ${d.invoice_date ? html` · factura ${date(d.invoice_date)}` : ''}
                ${d.ecf_signed_on ? html` · e-CF firmado ${date(d.ecf_signed_on)}` : ''}
                ${canAnnul
                  ? html`<button type="button" class="btn sm" style="margin-left:8px" data-annul="${d.id}" data-folio="${d.folio}" data-status="${d.status}">Anular esta radicación…</button>`
                  : html`<span class="small muted" style="margin-left:8px">(estado "${d.status_label || d.status}" no admite anulación — emita nota de crédito)</span>`}
              </li>`;
            })}
          </ul>
          <p class="small" style="margin:8px 0 0">Cambie el e-NCF o anule la radicación enlazada para desbloquear el guardado.</p>
        </div>`);
        // Enlazar botones de anular
        box.querySelectorAll('[data-annul]').forEach((btn) => {
          btn.addEventListener('click', async () => {
            const targetId = btn.dataset.annul;
            const folio = btn.dataset.folio;
            const wasRadicada = btn.dataset.status === 'radicada';
            try {
              const ok = await formDialog({
                title: `Anular radicación ${folio}`,
                submitLabel: wasRadicada ? 'Anular (ya radicada)' : 'Anular',
                body: html`
                  <p class="small">Esta acción marca la radicación <b class="mono">${folio}</b> como <b>Anulada</b> y libera su e-NCF para que pueda usarlo en este lote. Queda registro en el historial de la radicación.</p>
                  ${wasRadicada
                    ? html`<div class="note bad" style="margin:8px 0" role="alert">
                        <b>Atención:</b> esta radicación ya fue entregada a la ARS. Anularla en SOFA no la retira de la ARS — coordine aparte con la aseguradora (p. ej. nota de crédito). Confirme que tiene esa gestión en marcha.
                      </div>
                      <div class="field"><label><input type="checkbox" name="confirm" required> Confirmo que esta radicación puede anularse en SOFA y que la gestión con la ARS está en marcha.</label></div>`
                    : ''}
                  <div class="field">
                    <label for="an_r">Motivo de la anulación *</label>
                    <textarea id="an_r" name="reason" required minlength="${wasRadicada ? 30 : 10}" rows="3" placeholder="${wasRadicada ? 'Mínimo 30 caracteres (ya radicada): explique por qué y con qué gestión paralela ante la ARS' : 'Mínimo 10 caracteres'}"></textarea>
                    <span class="hint">Queda en la bitácora de la radicación.</span>
                  </div>
                `,
                onSubmit: async (d, form) => {
                  const reason = (d.reason || '').trim();
                  const min = wasRadicada ? 30 : 10;
                  if (reason.length < min) { fieldError(form.elements.reason, `Mínimo ${min} caracteres`); return false; }
                  if (wasRadicada && !d.confirm) { toast('Marque la confirmación doble para anular una radicación ya entregada.', 'bad'); return false; }
                  try {
                    await annulSubmission(targetId, reason, wasRadicada);
                    return true;
                  } catch (err) { toast(friendlyError(err), 'bad'); return false; }
                }
              });
              if (ok) {
                toast(`Radicación ${folio} anulada. Puede guardar el e-CF ahora.`, 'ok');
                if (typeof onAnnulled === 'function') onAnnulled();
              }
            } catch (err) { toast(friendlyError(err), 'bad'); }
          });
        });
      };
      let lookupToken = 0;
      const lookup = async (ncf, dupsBox) => {
        const myToken = ++lookupToken;
        if (!/^E\d{12}$/.test(ncf)) { renderDups(dupsBox, []); return; }
        try {
          const dups = await ncfDuplicates(id, ncf);
          if (myToken !== lookupToken) return;   // llegó resultado viejo tras otro cambio
          renderDups(dupsBox, dups, () => lookup(ncf, dupsBox));
        } catch { /* silencioso: no bloquear al usuario si el lookup falla */ }
      };
      try {
        const ok = await formDialog({ title: 'Factura electrónica (e-CF) del lote', submitLabel: 'Guardar e-CF',
          body: html`<p class="small">Datos del e-CF que el sistema de facturación del médico emitió para la ARS (factura de crédito fiscal electrónica).</p>
            <div class="form-grid"><div class="field"><label for="ec_n">e-NCF *</label><input id="ec_n" name="ncf" maxlength="13" placeholder="E310000000001" value="${/^E/.test(proposedNcf || '') ? proposedNcf : ''}"><span class="hint">E + 12 dígitos (ej. E31, E45)</span></div>
            <div class="field"><label for="ec_c">Código de seguridad *</label><input id="ec_c" name="code" maxlength="6" value="${cur.ecf_security_code || ''}"><span class="hint">6 caracteres impresos con el QR</span></div>
            <div class="field"><label for="ec_f">Fecha de firma *</label><input id="ec_f" name="signed" type="date" max="${todayISO()}" value="${cur.ecf_signed_on || ''}"></div>
            <div class="field"><label for="ec_s">Estado en la DGII *</label><select id="ec_s" name="status">${Object.entries(ECF_DGII).map(([k, [l]]) => o2(k, l, cur.ecf_dgii_status || 'en_proceso'))}</select><span class="hint">Según la consulta en el portal de su proveedor o de la DGII</span></div></div>
            <div id="ec_dups" aria-live="polite"></div>`,
          onOpen: (form) => {
            const input = form.elements.ncf;
            const dupsBox = form.querySelector('#ec_dups');
            if (!input || !dupsBox) return;
            let t = null;
            const trigger = () => { clearTimeout(t); t = setTimeout(() => lookup(input.value.trim().toUpperCase(), dupsBox), 350); };
            input.addEventListener('input', trigger);
            input.addEventListener('blur', () => lookup(input.value.trim().toUpperCase(), dupsBox));
            if (input.value) lookup(input.value.trim().toUpperCase(), dupsBox);   // pre-llenado desde cur.ncf
          },
          onSubmit: async (d, form) => {
            const n = (d.ncf || '').trim().toUpperCase();
            if (!/^E\d{12}$/.test(n)) { fieldError(form.elements.ncf, 'E + 12 dígitos (ej. E31, E45)'); return false; }
            if (!/^[A-Za-z0-9]{6}$/.test((d.code || '').trim())) { fieldError(form.elements.code, '6 letras o números'); return false; }
            if (!d.signed) { fieldError(form.elements.signed, 'Indique la fecha'); return false; }
            return setSubmissionEcf(id, { ncf: n, code: d.code.trim(), signed: d.signed, status: d.status });
          } });
        if (ok) { toast('e-CF del lote guardado', 'ok'); await refresh(); }
      } catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#sendBtn', box)?.addEventListener('click', async () => {
      if (['validation', 'duplicates', 'fiscal', 'fiscalCheck', 'docs', 'delivery'].some((key) => S.qualitySources?.[key]?.state === 'unavailable')) { toast('Hay comprobaciones no disponibles. Vuelve a comprobar el lote antes de registrar su envío.', 'bad'); return; }
      const { formDialog, opt } = await import('../utils/ui.js');
      const { DELIVERY_METHODS } = await import('../utils/constants.js');
      const fc = S.fcheck;
      const duplicateBlockers = uniqueDuplicates(S.duplicates || []).filter((d) => d.blocks_radicacion);
      if (duplicateBlockers.length) {
        toast(`Hay ${duplicateBlockers.length} posible(s) duplicado(s) de alto riesgo sin resolver. Revísalos antes de enviar.`, 'bad');
        document.getElementById('duplicateCard')?.scrollIntoView({ behavior: 'smooth', block: 'center' });
        return;
      }
      if (fc && !fc.ok) { toast('La factura fiscal no cuadra con las reclamaciones: corríjala o solicite la excepción antes de enviar.', 'bad'); document.getElementById('fisc')?.scrollIntoView({ behavior: 'smooth' }); return; }
      const dv = S.delivery || {};
      const n = await formDialog({ title: `Enviar ${S.sub.folio} a ${S.sub.ars_name}`, submitLabel: 'Registrar envío',
        body: html`<p class="small">Etapa <b>Enviada</b>: el lote salió hacia la ARS pero todavía no hay acuse. Cada reclamación queda "En poder del mensajero" con el responsable que indique.</p>
          <div class="form-grid">
            <div class="field"><label for="sn_d">Fecha de envío *</label><input id="sn_d" name="sentOn" type="date" value="${dv.sent_on || todayISO()}" max="${todayISO()}"></div>
            <div class="field"><label for="sn_v">Vía / mensajero *</label><input id="sn_v" name="via" list="sn_vl" maxlength="120" value="${dv.sent_via || ''}" placeholder="Mensajero SOFA (nombre), portal de la ARS, courier…">
              <datalist id="sn_vl">${DELIVERY_METHODS.map(([, l]) => html`<option value="${l}">`)}</datalist></div>
            <div class="field"><label for="sn_t">No. de guía o referencia</label><input id="sn_t" name="tracking" maxlength="60" value="${dv.sent_tracking || ''}"></div>
            <div class="field"><label for="sn_e">Evidencia (comprobante de envío)</label><select id="sn_e" name="evidence"><option value="">Sin evidencia</option>${S.docs.map((d) => opt(d.id, d.file_name, dv.sent_evidence_id))}</select></div></div>`,
        onSubmit: async (v, f) => {
          if (!v.sentOn) { fieldError(f.elements.sentOn, 'Indique la fecha'); return false; }
          if ((v.via || '').trim().length < 3) { fieldError(f.elements.via, 'Indique cómo se envió'); return false; }
          return markSubmissionSent(id, { sentOn: v.sentOn, via: v.via.trim(), tracking: v.tracking?.trim(), evidence: v.evidence || null });
        } }).catch((err) => { toast(friendlyError(err), 'bad'); return null; });
      if (n != null) { toast(`Envío registrado · ${n} reclamaciones en poder del mensajero`, 'ok'); await refresh(); }
    });
    $('#fiscExc', box)?.addEventListener('click', async () => {
      const { formDialog } = await import('../utils/ui.js');
      const fc = S.fcheck;
      const reason = await formDialog({ title: 'Autorizar diferencia con la factura fiscal', submitLabel: 'Autorizar excepción',
        body: html`<div class="note warn">Total de reclamaciones <b>${money(fc.total)}</b> · factura fiscal <b>${money(fc.fiscal_amount)}</b> · diferencia <b>${money(fc.difference)}</b></div>
          <div class="field"><label for="fx_r">Motivo (mín. 10 caracteres; queda en bitácora con su usuario, fecha, valor esperado y valor autorizado) *</label><textarea id="fx_r" name="reason" rows="3" class="input"></textarea></div>`,
        onSubmit: async (d, f) => { if ((d.reason || '').trim().length < 10) { fieldError(f.elements.reason, 'Mínimo 10 caracteres'); return false; } return d.reason.trim(); } });
      if (!reason) return;
      try { await authorizeFiscalDifference(id, reason); toast('Excepción fiscal autorizada y registrada', 'ok'); await refresh(); } catch (err) { toast(friendlyError(err), 'bad'); }
    });
    box.querySelectorAll('[data-adjust]').forEach((b) => b.addEventListener('click', async () => {
      const { adjustDialog } = await import('./claim-dialogs.js');
      const rows = S.dist.filter((x) => x.allocation_id === b.dataset.adjust && !x.superseded_at);
      const total = rows.reduce((t, x) => t + Number(x.amount), 0);
      const current = S.lines.map((l) => ({ service_line_id: l.id, folio: l.claim_folio, patient: l.patient_name, claimed: l.amount, amount: rows.find((x) => x.service_line_id === l.id)?.amount || 0 }));
      try { if (await adjustDialog({ id: b.dataset.adjust, amount: total }, current)) { toast('Reparto ajustado; el cálculo anterior queda en el historial', 'ok'); await refresh(); } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    $('#payBtn', box)?.addEventListener('click', async () => {
      try { const { paymentDialog } = await import('./finance-dialogs.js'); if (await paymentDialog({ orgId: S.sub.organization_id, arsId: S.sub.ars_id, submissionId: id })) { toast('Pago registrado', 'ok'); await refresh(); } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#glosaBtn', box)?.addEventListener('click', async () => {
      try { const { glosaDialog } = await import('./finance-dialogs.js'); const gid = await glosaDialog(S.sub, S.lines); if (gid) { toast('Glosa registrada', 'ok'); location.hash = `#/glosas/${gid}`; } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#retentionBtn', box)?.addEventListener('click', event => busy(event.currentTarget, async () => {
      const quote = retentionQuote(S.sub, ctx);
      if (!quote) return;
      const { formDialog } = await import('../utils/ui.js');
      const saved = await formDialog({
        title: 'Registrar retención de ley',
        body: html`<p>${S.sub.folio} · ${S.sub.ars_name}</p>
          <p>Aprobado: ${money(quote.approved)} · Pagado: ${money(quote.paid)}</p>
          <p><b>ISR del 15 %: ${money(quote.tax)}</b></p>
          <p>Confirma que la liquidación de la ARS identifica este importe como retención. El saldo quedará en cero.</p>
          <div class="field"><label for="taxProof">Constancia de la ARS (referencia y fecha)</label>
          <textarea id="taxProof" name="proof" required maxlength="500" rows="3"></textarea></div>
          <label><input type="checkbox" name="verified"> Verifiqué la retención en la liquidación</label>`,
        submitLabel: 'Confirmar retención',
        onSubmit: async ({proof, verified}, form) => {
          if (!proof.trim() || !verified) {
            fieldError(form.elements.proof, 'Indica la constancia y confirma la verificación.');
            return false;
          }
          const latest = await getSubmission(id);
          const current = retentionQuote(latest, ctx);
          if (!current || latest.id !== id || latest.ars_id !== S.sub.ars_id ||
              latest.status !== S.sub.status || current.approved !== quote.approved ||
              current.paid !== quote.paid || current.tax !== quote.tax) {
            throw new Error('El lote cambió o la retención ya no corresponde. Actualiza la ficha.');
          }
          if (!box.isConnected || !form.isConnected) return false;
          await setLegalRetention(id, current.tax, proof.trim());
          return true;
        }
      });
      if (saved) { toast('Retención de ley registrada.', 'ok'); await refresh(); }
    }));
    $('#del', box)?.addEventListener('click', async () => {
      if (!(await confirmDialog('Eliminar radicación', `Se eliminará ${S.sub.folio} con sus ${S.lines.length} servicios. Esta acción no se puede deshacer.`, 'Eliminar', true))) return;
      try { await deleteSubmission(id); toast('Radicación eliminada', 'ok'); location.hash = '#/radicaciones'; } catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#ff', box)?.addEventListener('submit', async (e) => {
      e.preventDefault();
      const f = e.target; const ncf = f.ncf.value.trim().toUpperCase();
      if (ncf && !isNCF(ncf)) { fieldError(f.ncf, 'Formato: B + 10 dígitos o E + 12 dígitos.'); return; }
      if(ncf !== (S.sub.ncf || '') && (/^E/.test(ncf)||/^E/.test(S.sub.ncf || ''))) {
        fieldError(f.ncf,'El e-NCF solo se guarda con «Registrar o actualizar e-CF». Administración debe indicar código de seguridad, fecha de firma y estado DGII. La fecha y las notas permanecen en este formulario.');
        return;
      }
      fieldError(f.ncf, null);
      await busy(e.submitter, async () => {
        try { await updateSubmission(id, { ncf: ncf || null, invoice_date: f.invoice_date.value || null, notes: f.notes.value.trim() || null }); pendingInvoice=null;toast('Factura guardada', 'ok'); await refresh(); }
        catch (err) { fieldError(f.ncf,err.code==='42501'?'Tu perfil no puede guardar estos datos fiscales. Si es un e-CF, usa su registro específico con Administración.':friendlyError(err));toast(friendlyError(err), 'bad'); }
      });
    });
    $('#addLine', box)?.addEventListener('click', async () => { try { if (await lineDialog(S.sub)) { toast('Servicio agregado', 'ok'); await refresh(); } } catch (err) { toast(friendlyError(err), 'bad'); } });
    $('#import', box)?.addEventListener('click', async () => {
      try {
        const r = await importDialog(S.sub); if (!r) return;
        await refresh();
        const errs = r.rows.filter((x) => !x.ok);
        toast(`${r.inserted} servicios agregados${r.duplicates ? ` · ${r.duplicates} duplicados omitidos` : ''}${r.errors ? ` · ${r.errors} con error` : ''}`, r.errors ? '' : 'ok');
        if (errs.length) {
          await confirmDialog('Filas no importadas', html`${errs.slice(0, 40).map((x) => html`<div class="small"><b>Fila ${x.row}:</b> ${x.error}</div>`)}${errs.length > 40 ? html`<div class="small muted">…y ${errs.length - 40} más</div>` : ''}`, 'Entendido');
        }
      } catch (err) { toast(friendlyError(err), 'bad'); }
    });
    box.querySelectorAll('[data-edit]').forEach((b) => b.addEventListener('click', async () => {
      const line = S.lines.find((l) => l.id === b.dataset.edit);
      try { if (await lineDialog(S.sub, line)) { toast('Servicio actualizado', 'ok'); await refresh(); } } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-rm]').forEach((b) => b.addEventListener('click', async () => {
      const line = S.lines.find((l) => l.id === b.dataset.rm);
      if (!(await confirmDialog('Eliminar servicio', `${line.patient_name} · ${date(line.service_date)} · ${money(line.amount)}`, 'Eliminar', true))) return;
      try { await deleteLine(line.id); toast('Servicio eliminado', 'ok'); await refresh(); } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-ck]').forEach((b) => b.addEventListener('click', async () => {
      const line = S.lines.find((l) => l.id === b.dataset.ck);
      await checklistDialog(line, S.reqs, S.checks, editable);
      await refresh();
    }));
    $('#fu', box)?.addEventListener('submit', async (e) => {
      e.preventDefault();
      const f = e.target; const file = f.file.files[0];
      const prob = file ? (file.type.startsWith('image/') ? null : fileProblem(file)) : 'Selecciona un archivo.';
      if (prob) { fieldError(f.file, prob); return; }
      fieldError(f.file, null);
      await busy(e.submitter, async () => {
        try {
          await uploadDocument({ orgId: S.sub.organization_id, submissionId: id, lineId: f.line.value || null, docType: f.type.value || null, file });
          toast('Documento guardado en el expediente', 'ok'); await refresh();
        } catch (err) { toast(friendlyError(err), 'bad'); }
      });
    });
    box.querySelectorAll('[data-open]').forEach((b) => b.addEventListener('click', async () => {
      const doc = S.docs.find((d) => d.id === b.dataset.open);
      try {
        const url = await openDocument(doc);
        if (url) paint($('#docLink', box), html`<div class="note">Tu navegador bloqueó la ventana. <a href="${url}" target="_blank" rel="noopener">Abrir ${doc.file_name}</a> (enlace válido por 5 minutos).</div>`);
      } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-drm]').forEach((b) => b.addEventListener('click', async () => {
      const doc = S.docs.find((d) => d.id === b.dataset.drm);
      if (!(await confirmDialog('Eliminar documento', `Se eliminará ${doc.file_name} del expediente.`, 'Eliminar', true))) return;
      try { await deleteDocument(doc); toast('Documento eliminado', 'ok'); await refresh(); } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
  }

  await refresh();
}

/** D2 · Factura fiscal del contador: total de reclamaciones = total de la factura */
function fiscalCard(sub, f, fc, names, role, docs, unchecked = false) {
  const locked = !!sub.submitted_on;
  const editable = !locked && can('fiscal.edit', role);
  const diff = fc?.difference;
  const excepted = fc?.excepted;
  const state = unchecked ? ['No comprobada', 'warn'] : !fc || !fc.registered ? ['Sin factura fiscal', 'warn'] : fc.matches ? ['Cuadra con las reclamaciones', 'ok'] : excepted ? ['Diferencia autorizada', 'warn'] : fc.mode === 'advertir' ? ['Diferencia (modo advertir)', 'warn'] : ['Diferencia: radicación bloqueada', 'bad'];
  // 1.7 · B4: e-CF del lote (obligatorio desde la fecha del cliente; la base no radica sin E31 aceptado por la DGII)
  const org = f.organizations || {}; const reqFrom = org.ecf_required_from; const required = reqFrom && reqFrom <= (f.invoice_date || todayISO());
  const ecfOk = /^E\d{12}$/.test(f.ncf || '') && f.ecf_security_code && ['aceptado', 'aceptado_condicional'].includes(f.ecf_dgii_status);
  const ecfBox = html`<div class="note ${required ? (ecfOk ? 'ok' : 'bad') : 'info'}" style="margin-top:10px"><b>Factura electrónica (e-CF):</b>
    ${required ? (ecfOk ? ' lista para radicar.' : ' obligatoria para este cliente; no se puede radicar sin e-NCF aceptado por la DGII.') : html` el cliente debe emitir e-CF desde el ${date(reqFrom)}${org.ecf_status ? ` (preparación: ${(ECF_CLIENT[org.ecf_status] || [org.ecf_status])[0].toLowerCase()})` : ''}.`}
    ${f.ecf_security_code ? html`<div class="small">e-NCF <span class="mono">${f.ncf}</span> · código de seguridad <span class="mono">${f.ecf_security_code}</span> · firmado el ${date(f.ecf_signed_on)} · <span class="pill ${(ECF_DGII[f.ecf_dgii_status] || ['', ''])[1]}">${(ECF_DGII[f.ecf_dgii_status] || [f.ecf_dgii_status])[0]}</span> (verificado el ${date(f.ecf_checked_on)})</div>` : ''}
    ${!locked && can('fiscal.edit', role) && ['admin', 'super_admin'].includes(role) ? html`<div><button class="btn sm" id="ecfBtn" type="button">${f.ecf_security_code ? 'Actualizar e-CF' : 'Registrar e-CF'}</button></div>` : ''}</div>`;
  return html`<div class="card" id="fisc" style="margin-top:14px"><h2>Factura fiscal del contador · <span class="pill ${state[1]}">${state[0]}</span></h2>
    ${ecfBox}
    ${unchecked ? html`<p class="note warn">No se pudo comprobar la factura fiscal contra las reclamaciones. Vuelve a comprobar antes de avanzar.</p>` : ''}
    ${!can('fiscal.edit',role)?html`<p class="note">El registro de la factura fiscal y del e-CF corresponde a Administración de SOFA. Tu perfil puede consultar estos datos.</p>`:''}
    <div class="grid two">
      <div>${editable ? html`<form id="fiscForm" novalidate class="form-grid">
          <div class="field"><label for="fi_n">No. de factura</label><input id="fi_n" name="fiscal_invoice_number" value="${f.fiscal_invoice_number || ''}" maxlength="40"></div>
          <div class="field"><label>NCF</label><div class="input" style="background:var(--surface-2)">${f.ncf ? html`<span class="mono">${f.ncf}</span>` : html`<span class="muted">Sin registrar</span>`}</div><button type="button" class="btn sm" data-invoice-focus>Ir al NCF en esta página</button></div>
          <div class="field"><label for="fi_m">Monto de la factura (RD$)</label><input id="fi_m" name="fiscal_amount" type="number" step="0.01" min="0" value="${f.fiscal_amount ?? ''}"></div>
          <div class="field"><label for="fi_c">Contador</label><input id="fi_c" name="accountant_name" value="${f.accountant_name || ''}" maxlength="120"></div>
          <div class="field"><label for="fi_rq">Solicitada al contador</label><input id="fi_rq" name="fiscal_requested_on" type="date" value="${f.fiscal_requested_on || ''}" max="${todayISO()}"></div>
          <div class="field"><label for="fi_rc">Recibida</label><input id="fi_rc" name="fiscal_received_on" type="date" value="${f.fiscal_received_on || ''}" max="${todayISO()}"></div>
          <div class="field" style="grid-column:1/-1"><label for="fi_d">Documento de la factura (expediente)</label><select id="fi_d" name="fiscal_document_id"><option value="">Sin adjuntar</option>${docs.map((d) => opt(d.id, d.file_name, f.fiscal_document_id))}</select></div>
          <div><button class="btn" type="submit">Guardar factura fiscal</button></div></form>`
        : kv([['No. de factura', f.fiscal_invoice_number], ['NCF', f.ncf ? html`<span class="mono">${f.ncf}</span>` : ''], ['Monto', f.fiscal_amount != null ? money(f.fiscal_amount) : ''], ['Contador', f.accountant_name],
            ['Entrega', f.delivery_method ? `${(DELIVERY_METHODS.find(([v]) => v === f.delivery_method) || [, f.delivery_method])[1]}${f.delivery_batch ? ` · lote ${f.delivery_batch}` : ''}${f.delivery_evidence_id ? ' · con evidencia' : ''}` : '']])}</div>
      <div>${fc ? html`<dl class="kv"><dt>Total de reclamaciones</dt><dd><b>${money(fc.total)}</b></dd><dt>Factura fiscal</dt><dd>${fc.registered ? money(fc.fiscal_amount) : '—'}</dd>
          <dt>Diferencia</dt><dd>${diff == null ? '—' : html`<b style="${Math.abs(diff) > 0.005 ? 'color:var(--bad)' : ''}">${money(diff)}</b>`}</dd></dl>
        ${excepted ? html`<div class="note warn small">EXCEPCIÓN FISCAL autorizada por ${names[f.fiscal_exception_by] || 'administrador'} el ${dateTime(f.fiscal_exception_at)} · esperado ${money(f.fiscal_exception_expected)} · autorizado ${money(f.fiscal_exception_amount)} · ${f.fiscal_exception_reason}</div>` : ''}
        ${fc.suspect_lines?.length ? html`<p class="small" style="margin-top:8px"><b>Reclamaciones a revisar:</b></p><div class="list">${fc.suspect_lines.map((x) => html`<div class="li"><div class="b"><div class="t1"><a href="#/reclamaciones/${x.id}" class="mono">${x.folio}</a> · ${x.patient} · ${money(x.amount)}</div><div class="t2">${x.issue || ''}${x.tariff != null ? ` · contrato ${money(x.tariff)}` : ''}</div></div></div>`)}</div>` : ''}
        ${fc.registered && !fc.matches && !excepted && !locked && can('fiscal.exception', role) ? html`<button class="btn" id="fiscExc" style="margin-top:8px">Autorizar diferencia (excepción)</button>` : ''}
        ${fc.registered && !fc.matches && !excepted && !locked && !can('fiscal.exception', role) ? html`<p class="small muted">Corrija las reclamaciones o la factura. Solo un administrador puede autorizar una diferencia.</p>` : ''}` : ''}</div>
    </div></div>`;
}

/** D4 · Reparto del pago por reclamación (automático proporcional + ajustes manuales con historial) */
function distributionCard(dist, lines, role) {
  const byAlloc = {};
  dist.forEach((x) => { (byAlloc[x.allocation_id] ||= []).push(x); });
  const lineBy = Object.fromEntries(lines.map((l) => [l.id, l]));
  return html`<div class="card" style="margin-top:14px"><h2>Pago distribuido por reclamación</h2>
    ${Object.entries(byAlloc).map(([alloc, rows]) => { const active = rows.filter((r) => !r.superseded_at); const old = rows.filter((r) => r.superseded_at); const p = rows[0].payments || {};
      return html`<div style="margin-bottom:14px"><div class="toolbar" style="margin:0 0 6px"><b>Pago ${date(p.paid_on)} · Ref. <span class="mono">${p.reference || '—'}</span> · ${money(active.reduce((t, r) => t + Number(r.amount), 0))}</b>
        ${can('payments.distribute', role) ? html`<button class="btn sm" data-adjust="${alloc}">Ajustar reparto</button>` : ''}</div>
        <div class="table-wrap"><table class="t"><thead><tr><th>Reclamación</th><th>Paciente</th><th class="n">Reclamado</th><th class="n">Pagado</th><th>Método</th></tr></thead><tbody>
        ${active.map((r) => { const l = lineBy[r.service_line_id] || {}; return html`<tr><td><a class="mono" href="#/reclamaciones/${r.service_line_id}">${l.claim_folio || '—'}</a></td><td>${l.patient_name || ''}</td><td class="n">${money(l.amount)}</td><td class="n">${money(r.amount)}</td>
          <td class="small">${r.method === 'automatico' ? 'Proporcional' : r.method === 'manual' ? `Manual · ${r.reason || ''}` : 'Migrado'}</td></tr>`; })}</tbody></table></div>
        ${old.length ? html`<details><summary class="small">Repartos anteriores (${old.length} registros reemplazados)</summary><div class="list">${old.map((r) => html`<div class="li small"><div class="b">${lineBy[r.service_line_id]?.claim_folio || ''} · ${money(r.amount)} · ${r.method} · reemplazado ${dateTime(r.superseded_at)}</div></div>`)}</div></details>` : ''}</div>`; })}
  </div>`;
}

/** Iteración 14 · Aprobado vs. pagado por reclamación (aprobado = reclamado − glosa aceptada) */
function approvedPaidCard(rows, sub) {
  // La retención se registra por lote. Solo atribuirla si los importes por
  // reclamación cuadran con la retención registrada, al centavo.
  const cents = value => Math.round(Number(value || 0) * 100);
  const missing = value => value == null || String(value).trim() === '' || !Number.isFinite(Number(value));
  if (rows.some(row => missing(row.recognized) || missing(row.paid))) {
    return html`<div id="approved-paid" class="card"><h2>Aprobado vs. pagado por reclamación</h2>
      <p class="note warn">Faltan importes aprobados o pagados. No se puede verificar el saldo por reclamación.</p></div>`;
  }
  const registered = cents(sub.legal_retention);
  const items = rows.map(row => {
    const approved = cents(row.recognized);
    const paid = cents(row.paid);
    const gap = approved - paid;
    const isr = paid > 0 && gap > 0 && gap === Math.round(approved * 15 / 100) ? gap : 0;
    return { row, approved, paid, gap, isr };
  });
  const sum = fn => items.reduce((total, item) => total + fn(item), 0);
  const candidate = sum(item => item.isr);
  const matched = registered > 0 && registered === candidate;
  const unresolved = registered > 0 && !matched;
  const retention = item => matched ? item.isr : 0;
  const difference = item => item.gap - retention(item);
  const count = items.filter(item => difference(item) > 0).length;
  const approvedTotal = sum(i => i.approved);
  const paidTotal = sum(i => i.paid);
  const due = sum(item => Math.max(0, difference(item)));
  const excess = sum(item => Math.max(0, -difference(item)));
  const amount = value => money(value / 100);
  return html`<div class="card" id="approved-paid" style="margin-top:14px"><h2>Aprobado vs. pagado por reclamación</h2>
    <p class="sub">${unresolved ? html`<b>Retención de ${amount(registered)} sin distribuir.</b> Las diferencias se muestran antes de retención. Revise la distribución del pago.`
      : count ? html`<b style="color:var(--bad)">${num(count)} ${count === 1 ? 'reclamación' : 'reclamaciones'} con diferencia por cobrar: ${amount(due)}</b>`
      : 'Sin saldo pendiente por cobrar.'}
      ${excess ? html` Pagos en exceso: ${amount(excess)}.` : ''}
      Aprobado = reclamado menos glosa aceptada.</p>
    ${matched ? html`<p class="note info">Retención de ley (15 %): ${amount(registered)}. La diferencia descuenta el pago y la retención registrada.</p>` : ''}
    ${!registered && candidate ? html`<p class="note warn">${amount(candidate)} coinciden con el 15 % del importe aprobado en las reclamaciones correspondientes. Confirme la retención con el comprobante de la ARS antes de registrarla.</p>` : ''}
    <div class="claim-mobile">
      <div class="claim-balance">
        <span>Por cobrar en el lote</span><strong>${unresolved ? 'Por verificar' : amount(due)}</strong>
        <div>Aprobado <b>${amount(approvedTotal)}</b></div>
        ${matched && approvedTotal > 0 && paidTotal >= 0 && paidTotal + registered === approvedTotal && !excess
          ? html`<progress max="${approvedTotal}" value="${paidTotal}" aria-label="Proporción pagada del aprobado"></progress>` : ''}
        <div>Pagado <b>${amount(paidTotal)}</b></div>
        <div>Retención registrada <b>${amount(registered)}</b></div>
      </div>
      ${unresolved ? '' : html`<div class="claim-filters" role="group" aria-label="Filtrar reclamaciones">
        <button type="button" data-claim-filter="all" aria-pressed="true">Todas (${num(items.length)})</button>
        <button type="button" data-claim-filter="due" aria-pressed="false">Por cobrar (${num(count)})</button>
      </div>
      ${count ? '' : html`<p class="claim-empty" role="status">No hay reclamaciones pendientes de cobro.</p>`}`}
    </div>
    <div class="table-wrap"><table class="t cards"><thead><tr><th>Reclamación</th><th>Paciente</th><th>Estado</th><th class="n">Reclamado</th><th class="n">Glosado</th><th class="n">Aprobado</th><th class="n">Pagado</th><th class="n">Retención</th><th class="n">Diferencia</th><th>Último pago</th></tr></thead><tbody>
    ${items.map((item, index) => {
      const r = item.row;
      const d = difference(item);
      const [label, color] = retention(item) && r.claim_status === 'pago_parcial'
        ? ['Pagada con retención', 'ok'] : claimStatus(r.claim_status);
      return html`<tr data-due="${d > 0 ? 'yes' : 'no'}" class="${index === 0 ? 'claim-expanded' : ''}">
      <td data-l="Reclamación"><a class="mono" href="#/reclamaciones/${r.id}">${r.folio}</a>
        <button type="button" class="btn sm" data-claim-detail aria-expanded="${index === 0 ? 'true' : 'false'}"
          aria-label="Detalle de ${r.folio}">${index === 0 ? 'Ocultar' : 'Detalle'}</button></td><td data-l="Paciente">${r.patient_name}</td>
      <td data-l="Estado"><span class="pill ${color}">${label}</span></td><td data-l="Reclamado" class="n">${money(r.claimed)}</td><td data-l="Glosado" class="n">${money(r.glosado)}</td>
      <td data-l="Aprobado" class="n">${amount(item.approved)}</td><td data-l="Pagado" class="n">${amount(item.paid)}</td>
      <td data-l="Retención" class="n">${unresolved ? '—' : amount(retention(item))}</td>
      <td data-l="Diferencia" class="n" style="${d > 0 ? 'color:var(--bad);font-weight:600' : ''}">${amount(d)}</td>
      <td data-l="Último pago">${r.last_paid_on ? date(r.last_paid_on) : '—'}</td></tr>`; })}
    <tr class="claim-total" style="font-weight:600"><td colspan="3">Total del lote</td>
      <td class="n">${amount(sum(i => cents(i.row.claimed)))}</td><td class="n">${amount(sum(i => cents(i.row.glosado)))}</td>
      <td class="n">${amount(approvedTotal)}</td><td class="n">${amount(paidTotal)}</td>
      <td class="n">${unresolved ? '—' : amount(sum(retention))}</td><td class="n">${amount(sum(difference))}</td><td></td></tr></tbody></table></div></div>`;
}
