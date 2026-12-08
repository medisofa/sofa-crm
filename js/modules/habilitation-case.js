/** SOFA · Ficha de un caso de habilitación: etapas, datos del trámite, semáforo por requisito, evidencias e historial */
import { html, render as paint, raw, $ } from '../utils/dom.js';
import { loadingView, emptyView, errorView, toast, friendlyError, busy, opt, fieldError } from '../utils/ui.js';
import { openPrint, fillPrint } from '../utils/print-doc.js';
import { downloadCsv } from '../utils/filters.js';
import { sb } from '../supabase.js';
import { getCase, caseItems, updateItem, updateCase, moveCase, caseActivity, leadContact, resetClientSubmission, servicesCatalog, caseServices, setCaseServices, suggestedInspectionForms, caseInspectionForms, addInspectionFormToCase, setCaseFormStatus, removeCaseInspectionForm, STAGES, STAGE_LABEL, ITEM_STATUS, CASE_KIND, MODIFICATION_SUBKIND, INSPECTION_STATUS } from '../services/habilitation.js';
import { organizationContact, profileNames } from '../services/submissions.js';
import { listDocuments, uploadDocument, openDocument, fileProblem, sizeLabel, signedUrlsFor } from '../services/documents.js';
import { money, date, dateTime, todayISO } from '../utils/formatters.js';
import { can, isStaff } from '../utils/permissions.js';
import { waLink } from '../utils/whatsapp.js';

const NEXT = { diagnostico: 'correccion', correccion: 'ensamblaje', ensamblaje: 'depositado', depositado: 'inspeccion', inspeccion: 'habilitado' };
const NEXT_LABEL = { correccion: 'Diagnóstico listo: pasar a corrección', ensamblaje: 'Brechas resueltas: armar expediente', depositado: 'Registrar depósito en DGHA', inspeccion: 'Pasar a inspección', habilitado: 'Marcar habilitado' };

export async function render(main, ctx) {
  const id = ctx.arg; const edit = can('hab.edit', ctx.role); const staff = isStaff(ctx.role);
  paint(main, html`<div id="h">${loadingView(8)}</div>`);
  const box = $('#h', main);
  let S = {};
  let areaFilter = '';
  let _pendingWa = null; // WhatsApp notification pendiente tras un descarte

  async function refresh() {
    try {
      const c = await getCase(id);
      if (!c) { paint(box, emptyView('Caso no encontrado', 'No existe o tu rol no tiene acceso.', html`<a class="btn" href="#/habilitacion">Volver</a>`)); return; }
      const [items, docs, acts, contact, svcCat, caseSvcs, caseFms, sugFms] = await Promise.all([
        caseItems(id),
        listDocuments({ entityType: 'habilitation', entityId: id }),
        staff ? caseActivity(id).catch(() => []) : Promise.resolve([]),
        staff ? (c.organization_id ? organizationContact(c.organization_id) : c.lead_id ? leadContact(c.lead_id) : Promise.resolve(null)).catch(() => null) : Promise.resolve(null),
        servicesCatalog().catch(() => []),
        caseServices(id).catch(() => []),
        caseInspectionForms(id).catch(() => []),
        suggestedInspectionForms(id).catch(() => []),
      ]);
      const names = await profileNames(acts.map((a) => a.created_by)).catch(() => ({}));
      S = { c, items, docs, acts, contact, names, svcCat, caseSvcs, caseFms, sugFms }; draw();
    } catch (err) { console.error(err); paint(box, errorView(err)); }
  }

  function waMessage() {
    const { c, items } = S;
    const red = items.filter((i) => i.status === 'rojo'), yel = items.filter((i) => i.status === 'amarillo'), pend = items.filter((i) => i.status === 'pendiente');
    const lines = (arr) => arr.slice(0, 12).map((i) => `• ${i.requirement}${i.notes ? ` (${i.notes})` : ''}`).join('\n');
    return `Saludos. Resumen de la habilitación de ${c.establishment_name} (${c.ready_pct}% listo):\n`
      + (red.length ? `\nRequieren obra o inversión:\n${lines(red)}\n` : '')
      + (yel.length ? `\nCorregibles en menos de 15 días:\n${lines(yel)}\n` : '')
      + (pend.length ? `\nPendientes de revisar: ${pend.length}\n` : '')
      + (c.target_date ? `\nFecha objetivo: ${date(c.target_date)}.` : '') + '\n— SOFA';
  }

  function draw() {
    const { c, items, docs, acts, contact, names, svcCat, caseSvcs, caseFms, sugFms } = S;
    ctx.setTitle(c.folio || 'Habilitación');
    const idx = STAGES.indexOf(c.stage);
    const areas = [...new Set(items.map((i) => i.area))];
    const shown = areaFilter === 'abiertos' ? items.filter((i) => ['pendiente', 'amarillo', 'rojo'].includes(i.status)) : areaFilter ? items.filter((i) => i.area === areaFilter) : items;
    const docName = Object.fromEntries(docs.map((d) => [d.id, d]));
    const orgForDocs = c.organization_id || c.operator_id;
    const closed = ['habilitado', 'cancelado'].includes(c.stage);
    const wa = contact?.whatsapp ? waLink(contact.whatsapp, waMessage()) : null;

    // 5.61.0 · Servicios y formularios de inspección DHSES del caso.
    // El admin selecciona los servicios reales del cliente (agrupados por familia),
    // y el sistema sugiere los formularios de inspección DHSES aplicables a esos
    // servicios. Cada formulario añadido al caso lleva su estado y puede llevar
    // evidencia (archivo del expediente) adjunta. Esto afina el diagnóstico de
    // cumplimiento más allá del checklist genérico por tipo de establecimiento.
    const svcByFamily = (svcCat || []).reduce((acc, s) => { (acc[s.family_name] ||= []).push(s); return acc; }, {});
    const selectedSvcIds = new Set((caseSvcs || []).map((s) => s.service_id));
    function renderServicesCard() {
      const total = (svcCat || []).length;
      const chosen = selectedSvcIds.size;
      return html`<div class="card" style="margin-top:14px"><h2>Servicios del establecimiento · ${chosen} de ${total}</h2>
        <p class="sub">Marque los servicios que ofrece el establecimiento. Las sugerencias de formularios de inspección y los checklist específicos se ajustan a esta selección. Los servicios están agrupados por familia (base del catálogo de habilitación).</p>
        ${edit ? html`<div class="toolbar no-print" style="margin:0 0 8px">
          <button class="btn sm" id="svc-save-all" title="Guarda la selección actual">Guardar selección</button>
          <button class="btn sm" id="svc-clear" title="Desmarca todos">Desmarcar todos</button>
        </div>` : ''}
        <div class="form-grid" style="grid-template-columns:repeat(auto-fit,minmax(260px,1fr));gap:12px">
          ${Object.keys(svcByFamily).sort((a, b) => svcByFamily[a][0].family_sort - svcByFamily[b][0].family_sort).map((fam) => html`<div style="border:1px solid var(--line);border-radius:6px;padding:10px">
            <div style="font-weight:600;font-size:13px;margin-bottom:6px">${fam}</div>
            ${svcByFamily[fam].map((s) => html`<label style="display:flex;align-items:center;gap:8px;padding:3px 0;font-size:13px">
              <input type="checkbox" data-svc="${s.service_id}" ${selectedSvcIds.has(s.service_id) ? 'checked' : ''} ${edit ? '' : 'disabled'}>
              <span style="flex:1">${s.service_name} <span class="small muted">(${s.form_count} form.)</span></span>
            </label>`)}
          </div>`)}
        </div></div>`;
    }
    function renderInspectionFormsCard() {
      const cFms = caseFms || [];
      const sFms = sugFms || [];
      const criticosPend = cFms.filter((f) => f.is_critical && !['completado', 'aprobado'].includes(f.status)).length;
      return html`<div class="card" style="margin-top:14px"><h2>Formularios de inspección DHSES · ${cFms.length} en el expediente${sFms.length ? ` · ${sFms.length} sugerido${sFms.length === 1 ? '' : 's'}` : ''}</h2>
        <p class="sub">Formularios de inspección aplicables al expediente. Los sugeridos se calculan según los servicios seleccionados arriba y las vinculaciones del catálogo (DHSES/MSP). Al agregar un formulario al caso, puede subir evidencia de su cumplimiento y cambiar su estado conforme avanza.</p>
        ${criticosPend ? html`<div class="note warn" style="margin:8px 0" role="alert">Hay ${criticosPend} formulario${criticosPend === 1 ? '' : 's'} crítico${criticosPend === 1 ? '' : 's'} sin completar. DHSES normalmente no otorga habilitación con críticos abiertos.</div>` : ''}

        ${sFms.length ? html`<h3 style="font-size:13px;margin:14px 0 6px">Sugerencias según los servicios del cliente</h3>
          <div class="list">${sFms.map((f) => html`<div class="li" data-sug="${f.form_id}">
            <div class="b"><div class="t1"><span class="mono">${f.form_code}</span> · ${f.form_name}${f.is_critical ? html` <span class="pill bad" style="font-size:10px">Crítico</span>` : ''}</div>
              <div class="t2">${f.issuer}${f.description ? ` · ${f.description}` : ''}</div>
              <div class="t2" style="margin-top:2px"><span class="muted">Aplica a:</span> ${f.matched_services}</div></div>
            ${edit ? html`<button class="btn sm primary" data-add-form="${f.form_id}">+ Agregar al caso</button>` : ''}
          </div>`)}</div>` : (selectedSvcIds.size === 0 ? html`<p class="small muted">Marque servicios arriba para que el sistema sugiera formularios de inspección aplicables.</p>` : html`<p class="small muted">No hay formularios sugeridos para los servicios actuales. Si el cliente ofrece más, agréguelos arriba; o añada un formulario a mano desde el botón "Agregar formulario a mano".</p>`)}

        <h3 style="font-size:13px;margin:14px 0 6px">En el expediente (${cFms.length})</h3>
        ${cFms.length ? html`<div class="list">${cFms.map((f) => html`<div class="li" data-cif="${f.case_form_id}">
          <div class="b"><div class="t1"><span class="mono">${f.form_code}</span> · ${f.form_name}${f.is_critical ? html` <span class="pill bad" style="font-size:10px">Crítico</span>` : ''}
            <span class="pill ${INSPECTION_STATUS[f.status]?.[1] || ''}" style="font-size:10px">${INSPECTION_STATUS[f.status]?.[0] || f.status}</span></div>
            <div class="t2">${f.issuer}${f.description ? ` · ${f.description}` : ''}</div>
            ${f.document_id ? html`<div class="t2" style="margin-top:2px">📎 <button class="btn link" data-open="${f.document_id}">${f.document_name || 'Evidencia adjunta'}</button></div>` : ''}
            ${f.notes ? html`<div class="t2" style="margin-top:2px"><span class="muted">Notas:</span> ${f.notes}</div>` : ''}</div>
          ${edit ? html`<div class="ctl" style="gap:6px">
            <select class="input" data-cif-status="${f.case_form_id}" title="Estado">${Object.entries(INSPECTION_STATUS).map(([k, [l]]) => opt(k, l, f.status))}</select>
            <label class="btn sm" style="cursor:pointer" title="Subir evidencia del formulario">📎<input type="file" data-cif-upload="${f.case_form_id}" accept="application/pdf,image/jpeg,image/png,image/webp" hidden></label>
            <button class="btn sm" data-cif-notes="${f.case_form_id}" title="Editar notas">✎</button>
            <button class="btn sm danger" data-cif-remove="${f.case_form_id}" title="Quitar del caso">✕</button>
          </div>` : ''}
        </div>`)}</div>` : html`<p class="small muted">Aún no hay formularios agregados al expediente.</p>`}

        ${edit ? html`<div class="toolbar no-print" style="margin:10px 0 0">
          <button class="btn sm" id="cif-add-manual">+ Agregar formulario a mano</button>
        </div>` : ''}
      </div>`;
    }

    paint(box, html`
      <div class="page-head"><div class="t"><p class="no-print"><a href="#/habilitacion">← Habilitación</a></p>
        <h2>${c.establishment_name} <span class="pill ${c.stage === 'habilitado' ? 'ok' : c.stage === 'cancelado' ? '' : 'info'}">${STAGE_LABEL[c.stage]}</span>${c.renewal_seq > 1 ? html` <span class="pill info" title="Van ${c.renewal_seq - 1} renovación(es) de este establecimiento">Renovación n.º ${c.renewal_seq - 1}</span>` : ''}</h2>
        <p><span class="mono">${c.folio}</span> · ${c.establishment_type} · ${CASE_KIND[c.case_kind]}${c.case_subkind ? ` (${MODIFICATION_SUBKIND[c.case_subkind] || c.case_subkind})` : ''}${staff && (c.client_name || c.lead_company) ? ` · ${c.client_name || c.lead_company}` : ''}${c.owner_name ? ` · Responsable: ${c.owner_name}` : ''}</p></div>
        <div class="toolbar no-print" style="margin:0">
          ${edit && NEXT[c.stage] ? html`<button class="btn primary" data-move="${NEXT[c.stage]}">${NEXT_LABEL[NEXT[c.stage]]}</button>` : ''}
          ${edit && ['ensamblaje', 'depositado', 'inspeccion'].includes(c.stage) ? html`<button class="btn" data-move="correccion">Volver a corrección</button>` : ''}
          ${edit && closed ? html`<button class="btn" data-move="diagnostico">Reabrir</button>` : ''}
          ${edit && c.stage === 'habilitado' ? html`<button class="btn" id="renew">Abrir renovación</button>` : ''}
          ${staff && edit ? html`<label style="display:inline-flex;align-items:center;gap:6px;font-size:12px">Etapa: <select id="stage-jump" class="input" style="padding:6px 8px;height:auto" title="Como Administrador puede saltar directamente a cualquier etapa; el sistema pedirá un motivo de excepción si falta un requisito previo.">${STAGES.concat(['cancelado']).map((s) => opt(s, STAGE_LABEL[s], c.stage))}</select></label>` : ''}
          ${wa ? html`<a class="btn" target="_blank" rel="noopener" href="${wa}">Enviar brechas por WhatsApp</a>` : ''}
          <button class="btn" id="print">Imprimir informe de brechas</button>
          <button class="btn primary" id="print-expediente">Expediente completo (para el cliente)…</button>
          <button class="btn" id="print-dossier" title="Dossier con portada formal, checklist por área y cada evidencia embebida como anexo, listo para entregar a inspección DHSES">Dossier para inspector (DHSES)</button>
          <button class="btn" id="csv-hab">⬇ CSV requisitos</button>
          ${edit && !closed ? html`<button class="btn danger" data-move="cancelado">Cancelar</button>` : ''}
        </div></div>
      <ol class="stepper" aria-label="Etapas">${STAGES.map((s, i) => html`<li class="${c.stage === 'cancelado' ? '' : i < idx ? 'done' : i === idx ? 'now' : ''}" ${i === idx ? raw('aria-current="step"') : ''}>${i + 1}. ${STAGE_LABEL[s]}</li>`)}</ol>

      <div class="grid kpis">
        <div class="kpi"><div class="l">Listo</div><div class="v">${c.ready_pct}%</div><div class="h">${c.verde} de ${c.items_applicable} requisitos en verde</div></div>
        <div class="kpi"><div class="l">Semáforo</div><div class="v" style="font-size:18px"><span class="pill ok">${c.verde} verde</span> <span class="pill warn">${c.amarillo} amarillo</span> <span class="pill bad">${c.rojo} rojo</span></div><div class="h">${c.pendiente} sin evaluar · ${c.no_aplica} no aplican</div></div>
        <div class="kpi"><div class="l">Críticos abiertos</div><div class="v" style="${c.critical_open ? 'color:var(--bad)' : 'color:var(--ok)'}">${c.critical_open}</div><div class="h">Bloquean el ensamblaje</div></div>
        <div class="kpi"><div class="l">${c.stage === 'habilitado' ? 'Licencia vigente hasta' : 'Fecha objetivo'}</div><div class="v" style="font-size:20px">${c.stage === 'habilitado' ? date(c.license_valid_until) : date(c.target_date)}</div>
          <div class="h">${c.stage === 'habilitado' ? (c.license_days_left != null ? `${c.license_days_left} días` : '') : c.days_to_target != null ? (c.days_to_target < 0 ? `vencida hace ${-c.days_to_target} días` : `faltan ${c.days_to_target} días`) : ''}</div></div>
      </div>

      <div class="card" style="margin-top:14px"><h2>Datos del trámite</h2>
        ${edit ? html`<form id="fc" novalidate><div class="form-grid">
          <div class="field"><label for="c_target">Fecha objetivo</label><input id="c_target" name="target_date" type="date" value="${c.target_date || ''}"></div>
          <div class="field"><label for="c_file">No. de expediente DGHA</label><input id="c_file" name="dgha_file_number" value="${c.dgha_file_number || ''}" maxlength="60"></div>
          <div class="field"><label for="c_sub">Fecha de depósito</label><input id="c_sub" name="submitted_on" type="date" value="${c.submitted_on || ''}" max="${todayISO()}"></div>
          <div class="field"><label for="c_ins">Fecha de inspección</label><input id="c_ins" name="inspection_on" type="date" value="${c.inspection_on || ''}"></div>
          <div class="field"><label for="c_lic">No. de licencia</label><input id="c_lic" name="license_number" value="${c.license_number || ''}" maxlength="60"></div>
          <div class="field"><label for="c_val">Licencia vigente hasta</label><input id="c_val" name="license_valid_until" type="date" value="${c.license_valid_until || ''}"></div>
          <div class="field"><label for="c_pss">Código PSS (SISALRIL)</label><input id="c_pss" name="pss_code" value="${c.pss_code || ''}" maxlength="30"></div>
          <div class="field"><label for="c_fee">Honorario del servicio (RD$)</label><input id="c_fee" name="fee_amount" type="number" min="0" step="0.01" value="${c.fee_amount}"></div>
          <div class="field" style="grid-column:1/-1"><label for="c_notes">Notas</label><input id="c_notes" name="notes" value="${c.notes || ''}" maxlength="500"></div>
          </div><button class="btn" type="submit">Guardar datos</button></form>`
        : html`<dl class="kv"><dt>Expediente DGHA</dt><dd>${c.dgha_file_number || '—'}</dd><dt>Depositado</dt><dd>${date(c.submitted_on)}</dd><dt>Inspección</dt><dd>${date(c.inspection_on)}</dd>
            <dt>Licencia</dt><dd>${c.license_number || '—'}${c.license_valid_until ? ` · hasta ${date(c.license_valid_until)}` : ''}</dd><dt>Código PSS</dt><dd>${c.pss_code || '—'}</dd>${staff ? html`<dt>Honorario</dt><dd>${money(c.fee_amount)}</dd>` : ''}</dl>`}
      </div>

      <div class="card" style="margin-top:14px"><h2>Checklist de requisitos · ${items.length}</h2>
        <p class="sub">Verde: listo · Amarillo: corregible en menos de 15 días · Rojo: requiere obra o inversión. Los marcados <b>crítico</b> deben estar en verde para armar el expediente.</p>
        <div class="tabs no-print" id="areas" role="group" aria-label="Filtrar requisitos"><button data-a="" aria-pressed="${areaFilter === ''}">Todos</button><button data-a="abiertos" aria-pressed="${areaFilter === 'abiertos'}">Solo abiertos</button>${areas.map((a) => html`<button data-a="${a}" aria-pressed="${areaFilter === a}">${a.replace(/^\d+\.\s*/, '')}</button>`)}</div>
        ${shown.length ? areas.filter((a) => shown.some((i) => i.area === a)).map((a) => html`<h3 style="font-size:14px;margin:16px 0 2px">${a}</h3>
          ${shown.filter((i) => i.area === a).map((i) => html`<div class="hab-item" data-item="${i.id}">
            <span class="sem ${i.status}" aria-hidden="true"></span>
            <div><div style="font-weight:500">${i.requirement}${i.is_critical ? html` <span class="pill bad" style="font-size:10.5px">Crítico</span>` : ''}</div>
              <div class="small muted">${i.habilitation_requirements?.code || ''}${i.habilitation_requirements?.evidence_hint ? ` · Evidencia: ${i.habilitation_requirements.evidence_hint}` : ''}</div>
              ${edit ? html`<input class="input small" data-notes="${i.id}" value="${i.notes || ''}" placeholder="Observación o acción correctiva" maxlength="300" style="margin-top:6px;min-height:34px" aria-label="Observación">` : i.notes ? html`<div class="small" style="margin-top:4px">${i.notes}</div>` : ''}
              ${i.client_submitted_at ? html`<div class="small" style="margin-top:4px;color:var(--navy)"><b>Entregado por el cliente</b> · ${dateTime(i.client_submitted_at)}${edit ? html`${i.status !== 'verde' ? html` <button class="btn link" style="color:var(--ok);font-size:11px" data-approve-client="${i.id}">✓ Listo</button>` : ''} <button class="btn link" style="color:var(--bad);font-size:11px" data-reset-client="${i.id}">✕ Descartar</button>` : ''}${i.client_note ? html`<div class="muted">"${i.client_note}"</div>` : ''}${i.client_storage_path && i.client_file_name ? html`<div style="margin-top:2px"><button class="btn link" data-open-client="${i.client_storage_path}" data-client-name="${i.client_file_name}">📎 ${i.client_file_name}</button></div>` : ''}</div>` : ''}
              ${i.document_id && docName[i.document_id] ? html`<div class="small" style="margin-top:4px"><button class="btn link" data-open="${i.document_id}">Evidencia: ${docName[i.document_id].file_name}</button></div>` : ''}</div>
            <div class="ctl">
              ${edit ? html`<label class="sr-only" for="st-${i.id}">Estado</label><select id="st-${i.id}" class="input" data-status="${i.id}">${Object.entries(ITEM_STATUS).map(([k, [l]]) => opt(k, l, i.status))}</select>
                ${['amarillo', 'rojo'].includes(i.status) ? html`<label class="sr-only" for="due-${i.id}">Corregir antes de</label><input id="due-${i.id}" class="input" type="date" data-due="${i.id}" value="${i.due_on || ''}" title="Corregir antes de">` : ''}
                <label class="btn sm" style="cursor:pointer">Evidencia<input type="file" data-up="${i.id}" accept="application/pdf,image/jpeg,image/png,image/webp" hidden></label>`
              : html`<span class="pill ${ITEM_STATUS[i.status][1]}">${ITEM_STATUS[i.status][0]}</span>${i.due_on ? html`<span class="small muted">antes del ${date(i.due_on)}</span>` : ''}`}
            </div></div>`)}`)
          : html`<p class="small muted">Ningún requisito con este filtro.</p>`}
      </div>

      ${renderServicesCard()}
      ${renderInspectionFormsCard()}

      <div class="grid two" style="margin-top:14px">
        <div class="card"><h2>Expediente · ${docs.length} documentos</h2><div id="docLink"></div>
          ${docs.length ? html`<div class="list">${docs.map((d) => html`<div class="li"><div class="b"><div class="t1">${d.file_name}</div><div class="t2">${sizeLabel(d.size_bytes)} · ${dateTime(d.uploaded_at)}</div></div><button class="btn sm" data-open="${d.id}">Abrir</button></div>`)}</div>` : html`<p class="small muted">Sube la evidencia desde cada requisito.</p>`}</div>
        ${staff ? html`<div class="card"><h2>Historial</h2>${acts.length ? html`<div class="list">${acts.map((a) => html`<div class="li"><div class="b"><div class="t1" style="font-weight:500">${a.body}</div><div class="t2">${dateTime(a.occurred_at)}${names[a.created_by] ? ` · ${names[a.created_by]}` : ''}</div></div></div>`)}</div>` : html`<p class="small muted">Sin movimientos.</p>`}</div>` : ''}
      </div>`);
    bind(orgForDocs);
  }

  async function doMove(stage) {
    const d = await import('./habilitation-dialogs.js');
    let comment = null;
    if (stage === 'cancelado') { const r = await d.commentDialog('Cancelar el caso', true); if (!r) return; comment = r.comment; }
    try { await moveCase(id, stage, comment); toast(`Etapa: ${STAGE_LABEL[stage]}`, 'ok'); await refresh(); }
    catch (err) {
      const msg = String(err?.message || '');
      if (msg.includes('un Admin puede continuar')) {
        const reason = await d.overrideDialog(msg.replace(/ \(un Admin puede continuar.*\)$/, '')); if (!reason) return;
        try { await moveCase(id, stage, comment, reason); toast(`Etapa: ${STAGE_LABEL[stage]} (con excepción registrada)`, 'ok'); await refresh(); } catch (e2) { toast(friendlyError(e2), 'bad'); }
      } else toast(friendlyError(err), 'bad');
    }
  }

  function bind(orgForDocs) {
    box.querySelectorAll('[data-move]').forEach((b) => b.addEventListener('click', () => busy(b, () => doMove(b.dataset.move))));
    // 5.60.2 · Selector de etapa libre (solo Administración de SOFA). El RPC
    // move_habilitation_case ya autoriza saltos fuera de ruta para super_admin /
    // admin con motivo de excepción ≥10 chars. El dropdown expone todas las
    // etapas; si el servidor rechaza con "un Admin puede continuar…", doMove()
    // dispara overrideDialog para capturar el motivo. Si el admin cancela el
    // diálogo (o la llamada falla), revertimos el select al estado real.
    const stageJump = $('#stage-jump', box);
    if (stageJump) {
      stageJump.addEventListener('change', async () => {
        const target = stageJump.value;
        if (target === S.c.stage) return;
        const label = STAGE_LABEL[target] || target;
        const { confirmDialog } = await import('../utils/ui.js');
        const ok = await confirmDialog(`Cambiar etapa a "${label}"`, 'Como Administrador puede saltar directamente a esta etapa. Si faltan requisitos previos (requisitos sin evaluar, críticos abiertos, DGHA sin registrar, etc.) el sistema le pedirá el motivo de la excepción, que queda registrado en el historial del caso.', 'Sí, cambiar etapa');
        if (!ok) { stageJump.value = S.c.stage; return; }
        try { await doMove(target); }
        finally { stageJump.value = S.c.stage; }
      });
    }
    $('#print', box)?.addEventListener('click', () => {
      const { c, items } = S;
      const w = openPrint();
      if (!w) return;
      const fecha = new Date().toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' });
      const areas = [...new Set(items.map((i) => i.area))];
      const brechas = items.filter((i) => ['rojo', 'amarillo', 'pendiente'].includes(i.status));
      const areasBrechas = areas.filter((a) => brechas.some((i) => i.area === a));
      const statusLabel = { rojo: 'Rojo — obra/inversión', amarillo: 'Amarillo — < 15 días', pendiente: 'Sin evaluar' };
      const blocks = [
        { table: { head: ['Concepto', 'Estado'],
            rows: [
              ['Establecimiento', c.establishment_name],
              ['Tipo', c.establishment_type],
              ['Folio', c.folio || '—'],
              ['Expediente DGHA', c.dgha_file_number || '—'],
              ['Etapa', STAGE_LABEL[c.stage]],
              ['Avance', `${c.ready_pct}% (${c.verde} de ${c.items_applicable} requisitos en verde)`],
              ['Críticos abiertos', String(c.critical_open)],
              ['Semáforo amarillo', String(c.amarillo)],
              ['Semáforo rojo', String(c.rojo)],
              ['Sin evaluar', String(c.pendiente)],
              ['Fecha objetivo', c.target_date ? new Date(`${c.target_date}T00:00:00`).toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' }) : '—'],
            ], right: [] } },
        brechas.length
          ? { h: `Brechas por corregir (${brechas.length})` }
          : { p: 'No hay brechas: todos los requisitos aplicables están en verde. El establecimiento cumple con la normativa vigente.' },
        ...areasBrechas.flatMap((a) => {
          const rows = brechas.filter((i) => i.area === a);
          return [
            { h: a },
            { table: { head: ['Código', 'Requisito', 'Estado', 'Acción correctiva', 'Corregir antes de'],
                rows: rows.map((i) => [
                  i.habilitation_requirements?.code || '—',
                  (i.is_critical ? '★ ' : '') + i.requirement,
                  statusLabel[i.status] || i.status,
                  i.notes || '—',
                  i.due_on ? new Date(`${i.due_on}T00:00:00`).toLocaleDateString('es-DO') : '—',
                ]), right: [] } },
          ];
        }),
      ];
      fillPrint(w, `Informe de Brechas Normativas · ${c.establishment_name}`, `DGHA/MSPAS · Generado el ${fecha}`, blocks);
    });
    // 5.60.1 · Expediente completo del caso de habilitación para entregar al cliente.
    // A diferencia del "Informe de brechas" (que lista solo lo abierto), este arma:
    //   - Datos del trámite (DGHA, licencia, fechas, honorario) para constancia.
    //   - TODOS los requisitos aplicables por área, con estado, observación y si
    //     tiene evidencia digital en el expediente.
    //   - Índice del expediente: lista de archivos cargados con nombre, tamaño y fecha.
    //   - Pie con líneas de firma (responsable del caso + representante del cliente).
    // Se imprime vía openPrint() y el cliente "Guardar como PDF" desde el navegador.
    // 5.60.2 · El botón "Expediente completo" ahora abre primero un diálogo con
    // vista previa + checklist de validación del expediente. Se arman los blocks
    // una vez; el checklist se calcula de los mismos datos, el admin revisa qué
    // está completo y qué no, y al confirmar se dispara el openPrint con los
    // mismos blocks. No bloquea: el admin puede imprimir aunque haya warnings
    // (quedan documentados en el PDF con el estado real), pero se destacan en
    // rojo los que faltan para que no se entregue un expediente parcial sin saberlo.
    function buildExpedienteBlocks() {
      const { c, items, docs } = S;
      const fecha = new Date().toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' });
      const dmy = (iso) => iso ? new Date(`${iso}T00:00:00`).toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' }) : '—';
      const aplicables = items.filter((i) => i.status !== 'no_aplica');
      const areas = [...new Set(aplicables.map((i) => i.area))];
      const docById = Object.fromEntries(docs.map((d) => [d.id, d]));
      const statusLabel = { verde: 'Verde — listo', amarillo: 'Amarillo — corregible < 15 días', rojo: 'Rojo — obra/inversión', pendiente: 'Sin evaluar' };
      const blocks = [
        { table: { head: ['Concepto', 'Valor'],
            rows: [
              ['Establecimiento', c.establishment_name],
              ['Tipo', c.establishment_type],
              ['Folio SOFA', c.folio || '—'],
              ['Tipo de trámite', CASE_KIND[c.case_kind] + (c.case_subkind ? ` (${MODIFICATION_SUBKIND[c.case_subkind] || c.case_subkind})` : '')],
              ['Etapa actual', STAGE_LABEL[c.stage]],
              ['Avance', `${c.ready_pct}% (${c.verde} de ${c.items_applicable} requisitos aplicables en verde)`],
              ['Semáforo', `${c.verde} verde · ${c.amarillo} amarillo · ${c.rojo} rojo · ${c.pendiente} sin evaluar · ${c.no_aplica} no aplican`],
              ['Críticos abiertos', String(c.critical_open)],
              ['Expediente DGHA', c.dgha_file_number || '—'],
              ['Fecha de depósito', dmy(c.submitted_on)],
              ['Fecha de inspección', dmy(c.inspection_on)],
              ['N.º de licencia', c.license_number || '—'],
              ['Licencia vigente hasta', dmy(c.license_valid_until)],
              ['Código PSS (SISALRIL)', c.pss_code || '—'],
              ['Fecha objetivo', dmy(c.target_date)],
              ['Notas del caso', c.notes || '—'],
            ], right: [] } },
        { h: `Checklist de requisitos aplicables (${aplicables.length})` },
        { p: 'A continuación el estado detallado de cada requisito aplicable al trámite, agrupado por área normativa. Los marcados con ★ son críticos: deben estar en verde para armar el expediente ante la DGHA.' },
        ...areas.flatMap((a) => {
          const rows = aplicables.filter((i) => i.area === a);
          return [
            { h: a },
            { table: { head: ['Código', 'Requisito', 'Estado', 'Observación / acción', 'Evidencia'],
                rows: rows.map((i) => [
                  i.habilitation_requirements?.code || '—',
                  (i.is_critical ? '★ ' : '') + i.requirement,
                  statusLabel[i.status] || i.status,
                  i.notes || '—',
                  i.document_id && docById[i.document_id] ? `✓ ${docById[i.document_id].file_name}` : i.client_file_name ? `✓ ${i.client_file_name} (cliente)` : '—',
                ]), right: [] } },
          ];
        }),
        { h: `Índice del expediente digital (${docs.length} documento${docs.length === 1 ? '' : 's'})` },
        docs.length
          ? { table: { head: ['#', 'Archivo', 'Tamaño', 'Cargado'],
              rows: docs.map((d, idx) => [String(idx + 1), d.file_name, sizeLabel(d.size_bytes), new Date(d.uploaded_at).toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' })]), right: ['Tamaño'] } }
          : { p: 'Aún no hay archivos subidos al expediente digital.' },
        { h: 'Constancia de entrega' },
        { p: 'Este expediente resume el estado del trámite de habilitación del establecimiento al momento de su emisión. El cliente declara haber recibido copia digital o impresa de los documentos listados en el índice.' },
        { table: { head: ['Responsable', 'Nombre y firma', 'Fecha'],
            rows: [
              ['Por SOFA (responsable del caso)', c.owner_name || '____________________________', fecha],
              ['Por el cliente (representante)', '____________________________', '____________________________'],
            ], right: [] } },
      ];
      return { fecha, aplicables, areas, blocks, title: `Expediente de Habilitación · ${c.establishment_name}`, sub: `SOFA · Folio ${c.folio || '—'} · Generado el ${fecha}` };
    }
    function expedienteChecklist() {
      const { c, items, docs } = S;
      const aplicables = items.filter((i) => i.status !== 'no_aplica');
      const pendientes = aplicables.filter((i) => i.status === 'pendiente').length;
      const verdes = aplicables.filter((i) => i.status === 'verde');
      const verdesSinEvidencia = verdes.filter((i) => !i.document_id && !i.client_file_name).length;
      return [
        { key: 'dgha', ok: !!c.dgha_file_number, label: 'Número de expediente DGHA registrado', detail: c.dgha_file_number || 'Sin registrar — recomendado antes de entregar' },
        { key: 'owner', ok: !!c.owner_name, label: 'Responsable del caso asignado', detail: c.owner_name || 'Sin asignar' },
        { key: 'eval', ok: pendientes === 0, label: 'Todos los requisitos aplicables evaluados', detail: pendientes === 0 ? `${aplicables.length} evaluados` : `${pendientes} sin evaluar` },
        { key: 'critical', ok: c.critical_open === 0, label: 'Sin requisitos críticos abiertos', detail: c.critical_open === 0 ? 'Todos los críticos en verde' : `${c.critical_open} críticos abiertos` },
        { key: 'rojo', ok: c.rojo === 0, warn: c.rojo > 0, label: 'Sin requisitos en rojo', detail: c.rojo === 0 ? 'Sin obras pendientes' : `${c.rojo} rojos (requieren obra o inversión)` },
        { key: 'docs', ok: docs.length > 0, label: 'Expediente digital con al menos un archivo', detail: `${docs.length} documento${docs.length === 1 ? '' : 's'} cargados` },
        { key: 'ev-verde', ok: verdesSinEvidencia === 0, warn: verdesSinEvidencia > 0 && verdesSinEvidencia < verdes.length, label: 'Evidencia digital por cada requisito verde', detail: verdesSinEvidencia === 0 ? `${verdes.length}/${verdes.length} con evidencia` : `${verdes.length - verdesSinEvidencia}/${verdes.length} con evidencia — ${verdesSinEvidencia} sin archivo` },
        { key: 'target', ok: !!c.target_date, label: 'Fecha objetivo definida', detail: c.target_date ? new Date(`${c.target_date}T00:00:00`).toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' }) : 'Sin fecha objetivo' },
      ];
    }
    $('#print-expediente', box)?.addEventListener('click', async () => {
      const { c, items, docs } = S;
      const { formDialog } = await import('../utils/ui.js');
      const built = buildExpedienteBlocks();
      const checks = expedienteChecklist();
      const okCount = checks.filter((x) => x.ok).length;
      const warnCount = checks.filter((x) => !x.ok && x.warn).length;
      const badCount = checks.filter((x) => !x.ok && !x.warn).length;
      const icon = (x) => x.ok ? html`<span style="color:var(--ok);font-weight:700">✓</span>` : x.warn ? html`<span style="color:var(--warn);font-weight:700">!</span>` : html`<span style="color:var(--bad);font-weight:700">✗</span>`;
      await formDialog({
        title: 'Expediente completo (para el cliente)',
        submitLabel: 'Imprimir y entregar',
        wide: true,
        body: html`
          <div class="grid" style="gap:14px;grid-template-columns:1fr 1fr">
            <div>
              <h3 style="margin:0 0 8px;font-size:14px">Checklist de validación</h3>
              <p class="small muted" style="margin:0 0 10px">Revisión automática del expediente antes de entregarlo. Puede imprimir con observaciones pendientes, pero se recomienda cerrar los rojos primero.</p>
              <div class="note ${badCount ? 'bad' : warnCount ? 'warn' : 'ok'}" style="margin-bottom:10px">
                <b>${okCount} de ${checks.length} verificaciones OK</b>${badCount ? ` · ${badCount} falta${badCount === 1 ? '' : 'n'}` : ''}${warnCount ? ` · ${warnCount} advertencia${warnCount === 1 ? '' : 's'}` : ''}
              </div>
              <ul style="list-style:none;padding:0;margin:0">
                ${checks.map((x) => html`<li style="display:flex;gap:10px;align-items:start;padding:8px 0;border-top:1px solid var(--line)">
                  <div style="min-width:18px;text-align:center">${icon(x)}</div>
                  <div style="flex:1"><div style="font-weight:500">${x.label}</div><div class="small muted">${x.detail}</div></div>
                </li>`)}
              </ul>
            </div>
            <div>
              <h3 style="margin:0 0 8px;font-size:14px">Vista previa del documento</h3>
              <div style="border:1px solid var(--line);border-radius:6px;padding:12px;background:var(--panel);max-height:60vh;overflow:auto">
                <div style="font-size:12px;color:var(--muted);margin-bottom:4px">${built.sub}</div>
                <h4 style="margin:0 0 10px;font-size:16px">${built.title}</h4>
                <div class="small"><b>§1 Datos del trámite</b> — establecimiento, folio SOFA, etapa, avance, semáforo completo, expediente DGHA, licencia, fechas, notas (16 campos).</div>
                <div class="small" style="margin-top:6px"><b>§2 Checklist de requisitos (${built.aplicables.length} aplicables)</b> — todos los requisitos agrupados por área (${built.areas.length} área${built.areas.length === 1 ? '' : 's'}), con estado, observación y referencia de evidencia digital.</div>
                <details style="margin-top:4px"><summary class="small" style="cursor:pointer">Ver áreas incluidas</summary><ul class="small muted" style="margin:4px 0 0 18px">${built.areas.map((a) => html`<li>${a}</li>`)}</ul></details>
                <div class="small" style="margin-top:6px"><b>§3 Índice del expediente digital (${docs.length} documento${docs.length === 1 ? '' : 's'})</b>${docs.length ? '' : ' — vacío'}</div>
                ${docs.length ? html`<details style="margin-top:4px"><summary class="small" style="cursor:pointer">Ver archivos</summary><ul class="small muted" style="margin:4px 0 0 18px">${docs.map((d) => html`<li>${d.file_name} <span class="muted">(${sizeLabel(d.size_bytes)})</span></li>`)}</ul></details>` : ''}
                <div class="small" style="margin-top:6px"><b>§4 Constancia de entrega</b> — líneas de firma para el responsable del caso${c.owner_name ? ` (${c.owner_name})` : ''} y el representante del cliente.</div>
              </div>
            </div>
          </div>
        `,
        onSubmit: () => {
          const w = openPrint();
          if (!w) { toast('El navegador bloqueó la ventana de impresión', 'bad'); return false; }
          fillPrint(w, built.title, built.sub, built.blocks);
          return true;
        },
      });
    });
    // 5.61.0 · Dossier para el inspector DHSES: documento formal que el equipo entrega en la
    // inspección presencial. Diferencias con el expediente tabular de arriba:
    //   - Portada con instrucciones al inspector y resumen ejecutivo del cumplimiento.
    //   - Checklist por área con una fila por requisito aplicable.
    //   - CADA evidencia va embebida como anexo numerado: imágenes se muestran en línea
    //     (signed URL de 10 minutos), los PDF llevan un recuadro con enlace temporal al archivo
    //     (no se embeben con <iframe> porque Supabase Storage prohíbe framing cross-origin).
    //   - Se muestra una nota roja cuando un requisito no tiene evidencia subida,
    //     para que el inspector tenga constancia visual de la brecha.
    //   - Pie con líneas de firma del inspector DHSES y del responsable SOFA.
    // Nota: `window.open` debe llamarse en el click síncrono o el navegador la bloquea;
    // por eso abrimos la ventana primero, luego firmamos URLs y rellenamos el contenido.
    $('#print-dossier', box)?.addEventListener('click', async (e) => {
      const btn = e.currentTarget;
      const w = openPrint();
      if (!w) return;
      btn.disabled = true; const prev = btn.textContent; btn.textContent = 'Preparando dossier…';
      try {
        const { c, items, docs } = S;
        // Firmar URLs para todos los docs vinculados al caso: los referenciados por un item,
        // más los subidos sueltos al expediente digital del caso (por si el inspector revisa anexos extra).
        const linkedIds = new Set(items.map((i) => i.document_id).filter(Boolean));
        const relevantDocs = docs.filter((d) => linkedIds.has(d.id) || d.entity_type === 'habilitation');
        const signed = await signedUrlsFor(relevantDocs, 600);

        const fecha = new Date().toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' });
        const dmy = (iso) => iso ? new Date(`${iso}T00:00:00`).toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' }) : '—';
        const aplicables = items.filter((i) => i.status !== 'no_aplica');
        const areas = [...new Set(aplicables.map((i) => i.area))];
        const docById = Object.fromEntries(docs.map((d) => [d.id, d]));
        const statusLabel = { verde: 'Verde — listo', amarillo: 'Amarillo — corregible < 15 días', rojo: 'Rojo — obra/inversión', pendiente: 'Sin evaluar' };
        const kindOf = (mime) => /^image\//.test(mime || '') ? 'image' : /pdf/i.test(mime || '') ? 'pdf' : 'pdf';

        // Numeramos los anexos en el orden en que aparecen las áreas y los requisitos.
        const anexos = [];
        const anexoByItem = {};
        for (const area of areas) {
          for (const i of aplicables.filter((x) => x.area === area)) {
            const doc = i.document_id && docById[i.document_id] ? docById[i.document_id] : null;
            if (doc || i.client_file_name) {
              anexos.push({ item: i, doc });
              anexoByItem[i.id] = anexos.length;
            }
          }
        }
        // El cliente también subió evidencias por su cuenta (habilitation_items.client_storage_path):
        // firmamos esos también para que el inspector pueda abrirlos.
        const clientPathSigned = {};
        const clientDocs = items
          .filter((i) => i.client_storage_path)
          .map((i) => ({ id: `client-${i.id}`, storage_path: i.client_storage_path, bucket: 'habilitation-documents' }));
        if (clientDocs.length) {
          Object.assign(clientPathSigned, await signedUrlsFor(clientDocs, 600));
        }

        const blocks = [
          { warn: 'Instrucciones al personal de inspección: este dossier consolida la evidencia documental del trámite. Cada anexo lleva un número que corresponde a la fila del checklist. Los enlaces temporales a los PDF caducan en 10 minutos desde la generación — descárguelos antes de cerrar la ventana si necesita archivarlos.' },
          { h: 'Datos del establecimiento' },
          { table: { head: ['Concepto', 'Valor'],
              rows: [
                ['Establecimiento', c.establishment_name],
                ['Tipo', c.establishment_type],
                ['Folio SOFA', c.folio || '—'],
                ['Tipo de trámite', CASE_KIND[c.case_kind] + (c.case_subkind ? ` (${MODIFICATION_SUBKIND[c.case_subkind] || c.case_subkind})` : '')],
                ['Etapa actual', STAGE_LABEL[c.stage]],
                ['Expediente DGHA', c.dgha_file_number || '—'],
                ['Fecha de depósito en DGHA', dmy(c.submitted_on)],
                ['Fecha de inspección', dmy(c.inspection_on)],
                ['Licencia anterior', c.license_number || '—'],
                ['Licencia vigente hasta', dmy(c.license_valid_until)],
                ['Código PSS (SISALRIL)', c.pss_code || '—'],
              ], right: [] } },
          { h: 'Resumen de cumplimiento' },
          { table: { head: ['Semáforo', 'Requisitos'],
              rows: [
                ['Verde (listo)', String(c.verde)],
                ['Amarillo (corregible < 15 días)', String(c.amarillo)],
                ['Rojo (obra/inversión)', String(c.rojo)],
                ['Sin evaluar', String(c.pendiente)],
                ['No aplican', String(c.no_aplica)],
                ['Críticos aún abiertos', String(c.critical_open)],
                ['Avance total', `${c.ready_pct}% (${c.verde} de ${c.items_applicable})`],
              ], right: [1] } },
          { h: `Checklist de requisitos aplicables (${aplicables.length})` },
          { p: 'Los marcados con ★ son críticos y deben estar en verde para que la DGHA emita la habilitación.' },
          ...areas.flatMap((area) => {
            const rows = aplicables.filter((i) => i.area === area);
            return [
              { h: area },
              { table: { head: ['Código', 'Requisito', 'Estado', 'Observación', 'Anexo'],
                  rows: rows.map((i) => [
                    i.habilitation_requirements?.code || '—',
                    (i.is_critical ? '★ ' : '') + i.requirement,
                    statusLabel[i.status] || i.status,
                    i.notes || '—',
                    anexoByItem[i.id] ? `Anexo ${anexoByItem[i.id]}` : i.client_storage_path ? 'Entregado por cliente · ver abajo' : '—',
                  ]), right: [] } },
            ];
          }),
          { page: true },
          { h: `Anexos documentales (${anexos.length})` },
          anexos.length
            ? { p: 'Cada anexo corresponde a la evidencia subida al expediente digital para el requisito indicado. Las imágenes se muestran en línea; los PDF llevan un enlace temporal.' }
            : { p: 'Aún no hay evidencias subidas al expediente digital. La inspección deberá requerir la documentación en el acto.' },
          ...anexos.map(({ item, doc }, idx) => {
            const n = idx + 1;
            const caption = `${item.habilitation_requirements?.code || ''} — ${item.requirement} · ${item.area}`.replace(/^\s+—\s+/, '');
            if (!doc) {
              return { anexo: { n, caption, kind: 'missing', note: `Evidencia pendiente de digitalizar. El cliente marcó "${item.client_file_name || 'sin nombre'}" como entregado.` } };
            }
            const src = signed[doc.id];
            if (!src) {
              return { anexo: { n, caption, kind: 'missing', note: `No se pudo generar el enlace temporal de ${doc.file_name}. Vuelva a abrir el dossier.` } };
            }
            return { anexo: { n, caption, kind: kindOf(doc.mime_type), src, fileName: doc.file_name } };
          }),
          ...(clientDocs.length ? [
            { page: true },
            { h: 'Evidencias entregadas por el cliente desde el portal' },
            ...items.filter((i) => i.client_storage_path).map((i, idx) => ({
              anexo: {
                n: `C${idx + 1}`,
                caption: `${i.habilitation_requirements?.code || ''} — ${i.requirement}`,
                kind: /\.(png|jpe?g|webp)$/i.test(i.client_file_name || '') ? 'image' : 'pdf',
                src: clientPathSigned[`client-${i.id}`],
                fileName: i.client_file_name,
              }
            })),
          ] : []),
          { page: true },
          { h: 'Constancia de inspección' },
          { p: 'El personal de inspección DHSES deja constancia de haber revisado el dossier y los anexos listados.' },
          { table: { head: ['Responsable', 'Nombre, cédula y firma', 'Fecha'],
              rows: [
                ['Inspector DHSES', '__________________________________', '____________________'],
                ['Representante del establecimiento', '__________________________________', '____________________'],
                ['Responsable SOFA del trámite', c.owner_name || '__________________________________', fecha],
              ], right: [] } },
        ];
        fillPrint(w, `Dossier de inspección · ${c.establishment_name}`, `DHSES/MSPAS · Folio ${c.folio || '—'} · Generado el ${fecha}`, blocks);
      } catch (err) {
        try { w.close(); } catch (_) {}
        toast(friendlyError(err) || 'No se pudo preparar el dossier.', 'bad');
      } finally {
        btn.disabled = false; btn.textContent = prev;
      }
    });
    $('#csv-hab', box)?.addEventListener('click', () => {
      const { c, items } = S;
      downloadCsv(`brechas-${c.folio || c.establishment_name.slice(0, 20).replace(/\s+/g, '-')}.csv`, [
        ['Área', 'Código', 'Requisito', 'Crítico', 'Estado', 'Observación / Acción correctiva', 'Corregir antes de'],
        ...items.map((i) => [
          i.area,
          i.habilitation_requirements?.code || '',
          i.requirement,
          i.is_critical ? 'Sí' : 'No',
          ITEM_STATUS[i.status]?.[0] || i.status,
          i.notes || '',
          i.due_on || '',
        ]),
      ]);
    });
    $('#areas', box)?.addEventListener('click', (e) => { const b = e.target.closest('[data-a]'); if (b) { areaFilter = b.dataset.a; draw(); } });
    $('#renew', box)?.addEventListener('click', async () => {
      const { caseDialog } = await import('./habilitation-dialogs.js');
      const c = S.c;
      try { const nid = await caseDialog({ name: c.establishment_name, type: c.establishment_type, orgId: c.organization_id, leadId: c.lead_id, kind: 'renovacion', target: c.license_valid_until, renewalOf: c.id }); if (nid) { toast(`Renovación n.º ${(c.renewal_seq || 1)} abierta`, 'ok'); location.hash = `#/habilitacion/${nid}`; } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#fc', box)?.addEventListener('submit', async (e) => {
      e.preventDefault(); const f = e.target;
      const v = Object.fromEntries(['target_date', 'dgha_file_number', 'submitted_on', 'inspection_on', 'license_number', 'license_valid_until', 'pss_code', 'notes'].map((k) => [k, f[k].value.trim() || null]));
      v.fee_amount = Number(f.fee_amount.value || 0);
      if (v.license_valid_until && v.license_valid_until < todayISO() && S.c.stage !== 'habilitado') { fieldError(f.license_valid_until, 'La vigencia ya pasó.'); return; }
      await busy(e.submitter, async () => { try { await updateCase(id, v); toast('Datos guardados', 'ok'); await refresh(); } catch (err) { toast(friendlyError(err), 'bad'); } });
    });
    box.querySelectorAll('[data-status]').forEach((s) => s.addEventListener('change', async () => {
      s.disabled = true;
      try { await updateItem(s.dataset.status, { status: s.value }); const it = S.items.find((i) => i.id === s.dataset.status); it.status = s.value; S.c = await getCase(id); draw(); }
      catch (err) {
        // 5.68.4 · Si el RPC falla el <select> conservaba el valor no guardado
        // y el usuario creía haber cambiado el estado. Revertimos al valor
        // realmente almacenado para que la UI refleje el estado efectivo.
        toast(friendlyError(err), 'bad');
        s.disabled = false;
        const real = S.items.find((i) => i.id === s.dataset.status)?.status;
        if (real) s.value = real;
      }
    }));
    box.querySelectorAll('[data-notes]').forEach((n) => n.addEventListener('change', async () => {
      try { await updateItem(n.dataset.notes, { notes: n.value.trim() || null }); S.items.find((i) => i.id === n.dataset.notes).notes = n.value.trim() || null; toast('Observación guardada', 'ok'); }
      catch (err) {
        // 5.68.4 · Idem que data-status: si falla el RPC revertimos el input
        // al valor stored para que el usuario no vea una observación fantasma.
        toast(friendlyError(err), 'bad');
        n.value = S.items.find((i) => i.id === n.dataset.notes)?.notes || '';
      }
    }));
    box.querySelectorAll('[data-due]').forEach((n) => n.addEventListener('change', async () => {
      try { await updateItem(n.dataset.due, { due_on: n.value || null }); S.items.find((i) => i.id === n.dataset.due).due_on = n.value || null; toast('Fecha guardada', 'ok'); }
      catch (err) {
        // 5.68.4 · Revertimos la fecha al stored si falla el RPC.
        toast(friendlyError(err), 'bad');
        n.value = S.items.find((i) => i.id === n.dataset.due)?.due_on || '';
      }
    }));
    box.querySelectorAll('[data-up]').forEach((inp) => inp.addEventListener('change', async () => {
      const file = inp.files[0]; if (!file) return;
      const prob = file.type.startsWith('image/') ? null : fileProblem(file);
      if (prob) { toast(prob, 'bad'); return; }
      try {
        const doc = await uploadDocument({ orgId: orgForDocs, entityType: 'habilitation', entityId: id, file, bucket: 'habilitation-documents' });
        await updateItem(inp.dataset.up, { document_id: doc.id });
        toast('Evidencia guardada', 'ok'); await refresh();
      } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-open]').forEach((b) => b.addEventListener('click', async () => {
      const doc = S.docs.find((d) => d.id === b.dataset.open); if (!doc) return;
      try { const url = await openDocument(doc); if (url) paint($('#docLink', box), html`<div class="note">Tu navegador bloqueó la ventana. <a href="${url}" target="_blank" rel="noopener">Abrir ${doc.file_name}</a> (válido ${doc.bucket === 'habilitation-documents' ? '60 segundos' : '5 minutos'}).</div>`); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-open-client]').forEach((b) => b.addEventListener('click', async () => {
      const pseudo = { storage_path: b.dataset.openClient, bucket: 'habilitation-documents', file_name: b.dataset.clientName };
      try { const url = await openDocument(pseudo); if (url) paint($('#docLink', box), html`<div class="note">Tu navegador bloqueó la ventana. <a href="${url}" target="_blank" rel="noopener">Abrir ${pseudo.file_name}</a> (válido 60 segundos).</div>`); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    // Banner WhatsApp pendiente tras un descarte (se genera en el handler y se consume aquí tras el refresh)
    if (_pendingWa) {
      const wa = _pendingWa; _pendingWa = null;
      const slot = document.createElement('div');
      slot.className = 'no-print';
      box.prepend(slot);
      paint(slot, html`<div class="note" style="display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-bottom:10px">
        <a class="btn sm" href="${waLink(wa.whatsapp, wa.message)}" target="_blank" rel="noopener">💬 Notificar al cliente por WhatsApp</a>
        <span class="small muted">Se abre WhatsApp con el mensaje pre-escrito</span>
        <button class="btn link small" id="wa-dismiss">Cerrar</button>
      </div>`);
      slot.querySelector('#wa-dismiss')?.addEventListener('click', () => slot.remove());
    }

    box.querySelectorAll('[data-approve-client]').forEach((b) => b.addEventListener('click', async () => {
      await busy(b, async () => {
        try {
          await updateItem(b.dataset.approveClient, { status: 'verde', due_on: null });
          toast('Requisito marcado como listo (verde).', 'ok');
          await refresh();
        } catch (err) { toast(friendlyError(err), 'bad'); }
      });
    }));
    box.querySelectorAll('[data-reset-client]').forEach((b) => b.addEventListener('click', async () => {
      const d = await import('./habilitation-dialogs.js');
      const r = await d.commentDialog('Descartar entrega del cliente', false);
      if (r === null) return;
      await busy(b, async () => {
        try {
          const item = S.items.find((i) => i.id === b.dataset.resetClient);
          const oldPath = await resetClientSubmission(b.dataset.resetClient, r.comment);
          // 5.68.4 · El DB ya reseteó client_storage_path. Si el remove de
          // Storage falla, el archivo queda huérfano en el bucket pero el
          // usuario ya no bloqueado. Registrar el fallo para auditoría en
          // vez de tragarlo silenciosamente — era deuda del audit §3.2.6.
          if (oldPath) await sb().storage.from('habilitation-documents').remove([oldPath])
            .catch((e) => console.warn('[habilitation] storage orphan tras reset, path:', oldPath, e));
          toast('Entrega descartada. El cliente puede volver a someter el requisito.', 'ok');
          if (S.contact?.whatsapp && item) {
            _pendingWa = {
              whatsapp: S.contact.whatsapp,
              message: [
                `Hola, revisamos su entrega en la habilitación MISPAS con SOFA.`,
                `El requisito «${item.requirement}» necesita una nueva entrega.`,
                r.comment ? r.comment : null,
                `Ingrese a su portal SOFA para volver a someterlo. ¡Gracias!`
              ].filter(Boolean).join('\n\n')
            };
          }
          await refresh();
        } catch (err) { toast(friendlyError(err), 'bad'); }
      });
    }));

    // Servicios del establecimiento: guardar la selección actual, o limpiar.
    const readSelectedSvcs = () => Array.from(box.querySelectorAll('input[type=checkbox][data-svc]:checked')).map((cb) => cb.dataset.svc);
    $('#svc-save-all', box)?.addEventListener('click', async (e) => {
      await busy(e.target, async () => {
        try { const n = await setCaseServices(id, readSelectedSvcs()); toast(`${n} servicio${n === 1 ? '' : 's'} guardado${n === 1 ? '' : 's'}. Sugerencias actualizadas.`, 'ok'); await refresh(); }
        catch (err) { toast(friendlyError(err), 'bad'); }
      });
    });
    $('#svc-clear', box)?.addEventListener('click', () => {
      box.querySelectorAll('input[type=checkbox][data-svc]').forEach((cb) => { cb.checked = false; });
    });

    // Formularios de inspección: agregar sugerido, cambiar estado, subir evidencia, editar notas, quitar.
    box.querySelectorAll('[data-add-form]').forEach((b) => b.addEventListener('click', async () => {
      await busy(b, async () => {
        try { await addInspectionFormToCase(id, b.dataset.addForm); toast('Formulario añadido al expediente', 'ok'); await refresh(); }
        catch (err) { toast(friendlyError(err), 'bad'); }
      });
    }));
    box.querySelectorAll('[data-cif-status]').forEach((sel) => sel.addEventListener('change', async () => {
      try { await setCaseFormStatus(sel.dataset.cifStatus, sel.value); toast('Estado del formulario actualizado', 'ok'); await refresh(); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-cif-upload]').forEach((inp) => inp.addEventListener('change', async () => {
      const f = inp.files?.[0]; if (!f) return;
      const problem = fileProblem(f); if (problem) { toast(problem, 'bad'); inp.value = ''; return; }
      // 5.68.4 · Resolver el formulario en memoria antes del upload para
      // preservar su estado actual. El fallback anterior ("en_proceso" si
      // .find() no encontraba) podía resetear un "aprobado"/"completado" a
      // "en_proceso" si el DOM quedaba desfasado tras un refresh concurrente.
      // Si no está en memoria, abortamos y pedimos recargar.
      const cif = S.caseFms.find((x) => x.case_form_id === inp.dataset.cifUpload);
      if (!cif) { toast('El formulario ya no está en el expediente. Recarga la ficha e intenta de nuevo.', 'bad'); inp.value = ''; return; }
      try {
        const doc = await uploadDocument({ orgId: orgForDocs, entityType: 'habilitation', entityId: id, file: f, bucket: 'habilitation-documents' });
        await setCaseFormStatus(cif.case_form_id, cif.status, null, doc.id);
        toast('Evidencia del formulario cargada', 'ok'); await refresh();
      } catch (err) { toast(friendlyError(err), 'bad'); inp.value = ''; }
    }));
    box.querySelectorAll('[data-cif-notes]').forEach((b) => b.addEventListener('click', async () => {
      const { formDialog } = await import('../utils/ui.js');
      const cif = S.caseFms.find((x) => x.case_form_id === b.dataset.cifNotes); if (!cif) return;
      // 5.68.4 · onSubmit marca `saved = true` solo si el RPC tuvo éxito.
      // Refrescar únicamente entonces evita un round-trip de 8 fuentes cuando
      // el usuario cancela el diálogo.
      let saved = false;
      await formDialog({
        title: `Notas · ${cif.form_code}`,
        submitLabel: 'Guardar notas',
        body: html`<div class="field"><label for="cn">Notas del formulario</label><textarea id="cn" name="notes" rows="4" maxlength="2000" placeholder="Observaciones de la inspección, pendientes, etc.">${cif.notes || ''}</textarea></div>`,
        onSubmit: async (d) => { try { await setCaseFormStatus(cif.case_form_id, cif.status, d.notes || null); saved = true; return true; } catch (err) { toast(friendlyError(err), 'bad'); return false; } }
      });
      if (saved) await refresh();
    }));
    box.querySelectorAll('[data-cif-remove]').forEach((b) => b.addEventListener('click', async () => {
      const cif = S.caseFms.find((x) => x.case_form_id === b.dataset.cifRemove); if (!cif) return;
      const { confirmDialog } = await import('../utils/ui.js');
      const ok = await confirmDialog(`Quitar ${cif.form_code} del expediente`, 'Se elimina el vínculo del formulario con este caso. La evidencia ya subida al expediente se mantiene en el bucket; solo se desvincula.', 'Quitar', true);
      if (!ok) return;
      try { await removeCaseInspectionForm(cif.case_form_id); toast('Formulario quitado', 'ok'); await refresh(); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    $('#cif-add-manual', box)?.addEventListener('click', async () => {
      const { formDialog } = await import('../utils/ui.js');
      const already = new Set((S.caseFms || []).map((f) => f.form_id));
      const allSvcForms = new Set();
      (S.sugFms || []).forEach((f) => allSvcForms.add(f.form_id));
      // Catálogo completo de formularios: lo obtenemos agrupando por código. Usamos sugFms para los detalles
      // ya cargados; para el resto haríamos una query — por ahora dejamos un selector con los ya conocidos y
      // los formularios del catálogo via el mismo RPC extendido se puede añadir después.
      const { data: cat } = await sb().from('habilitation_inspection_forms').select('id, code, name, issuer, is_critical').eq('is_active', true).order('is_critical', { ascending: false }).order('sort_order');
      const options = (cat || []).filter((f) => !already.has(f.id));
      if (!options.length) { toast('Ya añadió todos los formularios del catálogo a este caso', 'ok'); return; }
      // 5.68.4 · Idem que [data-cif-notes]: refrescar solo si realmente se
      // añadió un formulario, no si el usuario canceló.
      let added = false;
      await formDialog({
        title: 'Agregar formulario a mano',
        submitLabel: 'Agregar',
        body: html`<div class="field"><label for="fx">Formulario</label><select id="fx" name="form" required>${options.map((f) => html`<option value="${f.id}">${f.code} · ${f.name}${f.is_critical ? ' (crítico)' : ''}</option>`)}</select><span class="hint">Catálogo completo DHSES. Para aparecer en sugerencias automáticas, vincúlelo a servicios desde la administración del catálogo.</span></div>
                   <div class="field"><label for="fn">Notas (opcional)</label><input id="fn" name="notes" maxlength="500"></div>`,
        onSubmit: async (d) => { try { await addInspectionFormToCase(id, d.form, d.notes || null); added = true; return true; } catch (err) { toast(friendlyError(err), 'bad'); return false; } }
      });
      if (added) await refresh();
    });
  }
  await refresh();
}
