/**
 * SOFA · Ficha de una reclamación. Responde el principio rector de la Iteración 12:
 * qué servicio, paciente, médico, ARS, códigos, tarifa contratada en la fecha, cuánto se reclamó,
 * dónde está físicamente, quién es responsable, si fue validada / radicada, cuánto pagó la ARS,
 * si hubo glosa y cuánto queda pendiente.
 */
import { html, render as paint, $ } from '../utils/dom.js';
import { loadingView, emptyView, errorView, toast, friendlyError, busy } from '../utils/ui.js';
import { money, date, dateTime } from '../utils/formatters.js';
import { claimStatus, CLAIM_MOVE_LABELS, DISCREPANCY_STATUS, CARE_MODES } from '../utils/constants.js';
import { can, isStaff, canOpen } from '../utils/permissions.js';
import { profileNames, getSubmission, getLine } from '../services/submissions.js';
import { renderDossier } from './dossier-card.js';
import { runClaimPreaudit } from '../services/claim-agent-runner.js';
import { viewAsState } from '../utils/view-as-state.js';
import {
  archiveDuplicateClaim, getClaim, claimHistory, claimAudits, claimDiscrepancies, claimChecks, claimLocations, claimTransitions,
  claimPaymentLines, claimGlosaItems, recheckContract, claimTimeline, claimResubmissions, resubmitClaims,
  setBillingChannelViaClinica, revertBillingChannelToDirecto
} from '../services/claims.js';

const kv = (pairs) => html`<dl class="kv">${pairs.map(([k, v]) => html`<dt>${k}</dt><dd>${v == null || v === '' ? '—' : v}</dd>`)}</dl>`;
const CHECKS = [['contracted', 'Servicio contratado para el médico con la ARS'], ['tariff', 'Monto igual a la tarifa contractual (o diferencia autorizada)'],
  ['ident', 'Paciente y NSS registrados'], ['auth', 'Autorización registrada'], ['code', 'Servicio con código SIMON / CUPS'], ['docs', 'Documentos obligatorios completos'],
  ['duplicate', 'Sin duplicados', true], ['date', 'Fecha del servicio válida']];
/** Enlace solo si el rol puede abrir ese módulo; si no, el dato como texto */
const lnk = (href, role, content, cls = '') => (canOpen(href, role) ? html`<a href="${href}" class="${cls}">${content}</a>` : html`<span class="${cls}">${content}</span>`);
const careMode = (c) => CARE_MODES.find(([v]) => v === c)?.[1] || c;

export async function render(main, ctx) {
  const id = ctx.arg; const role = ctx.role;
  const staff = isStaff(role); const showMoney = can('claims.money', role);
  paint(main, html`<div id="cl">${loadingView(6)}</div>`);
  const box = $('#cl', main);
  let S = {};

  async function load() {
    const c = await getClaim(id);
    if (!c) return null;
    const [hist, audits, discs, checks, locs, trans, pays, glosas, timeline, resubs] = await Promise.all([
      claimHistory(id), claimAudits(id), claimDiscrepancies(id), claimChecks(id).catch(() => null), claimLocations(), claimTransitions(),
      showMoney ? claimPaymentLines(id).catch(() => []) : Promise.resolve([]), showMoney ? claimGlosaItems(id).catch(() => []) : Promise.resolve([]),
      claimTimeline(id).catch(() => []), claimResubmissions(id).catch(() => [])
    ]);
    const names = await profileNames([c.created_by, c.updated_by, ...hist.map((h) => h.changed_by), ...audits.map((a) => a.auditor_id),
      ...discs.flatMap((d) => [d.created_by, d.decided_by])].filter(Boolean)).catch(() => ({}));
    const sub = await getSubmission(c.submission_id);
    return { c, sub, hist, audits, discs, checks, locs, trans, pays, glosas, names, timeline, resubs };
  }
  async function refresh() {
    try {
      const d = await load();
      if (!d) { paint(box, emptyView('Reclamación no encontrada', 'No existe o tu usuario no tiene acceso a ella.', html`<a class="btn" href="#/reclamaciones">Volver</a>`)); return; }
      S = d; draw();
    } catch (err) { console.error(err); paint(box, errorView(err, 'rc')); box.querySelector('[data-retry]')?.addEventListener('click', refresh); }
  }

  function draw() {
    const { c, hist, audits, discs, checks, locs, trans, pays, glosas, names, timeline, resubs } = S;
    // Reenvío: solo reclamaciones devueltas por la ARS que no se han reenviado desde su última devolución
    const lastDev = hist.filter((h) => h.to_status === 'devuelta').map((h) => h.changed_at).sort().pop();
    const canResubmit = can('claims.resubmit', role) && lastDev && ['devuelta', 'en_validacion', 'con_inconsistencia', 'validada'].includes(c.claim_status)
      && !resubs.some((r) => r.created_at > lastDev);
    const [lbl, cls] = claimStatus(c.claim_status);
    ctx.setTitle(c.folio);
    const moves = trans.filter((t) => t.from_code === c.claim_status && t.allowed_roles.includes(role)
      && !(t.to_code === 'con_inconsistencia' || (t.to_code === 'validada' && c.claim_status !== 'lista_para_radicar')));
    const canAudit = can('claims.audit', role) && ['retirada', 'en_validacion', 'con_inconsistencia', 'devuelta'].includes(c.claim_status);
    const pendingDisc = discs.find((d) => d.status === 'pendiente');
    const who = (uid) => (uid ? names[uid] || 'Usuario' : '—');
    const lastAudit = audits[0];
    const radicada = ['radicada', 'en_proceso_ars', 'devuelta', 'pago_parcial', 'glosada', 'pagada', 'cerrada'].includes(c.claim_status);
    const authorizationEditable = ['super_admin', 'admin'].includes(role) && !ctx.viewAs && !viewAsState.active;
    const canCorrectTariff = can('tariffs.correct', role) && c.contracted && !ctx.viewAs && !viewAsState.active;
    const mayEdit = (line, lot) => !ctx.viewAs && !viewAsState.active && can('claims.edit', role) && lot
      && ['borrador', 'recibida', 'pendiente_documentos', 'en_depuracion'].includes(lot.status)
      && (role !== 'client' || lot.status === 'borrador')
      && (['client', 'capturer'].includes(role) ? ['pendiente_configuracion', 'capturada', 'pendiente_retiro']
        : ['pendiente_configuracion', 'capturada', 'pendiente_retiro', 'retirada', 'en_validacion', 'con_inconsistencia', 'devuelta']).includes(line.claim_status);
    const contentEditable = mayEdit(c, S.sub);
    const dateEditable = contentEditable && S.sub.period && !S.sub.submitted_on && c.service_date;

    paint(box, html`
    <div class="page-head"><div class="t"><p><a href="#/reclamaciones">← Reclamaciones</a></p>
      <h2><span class="mono">${c.folio}</span> <span class="pill ${cls}">${lbl}</span></h2>
      <p>${c.service_name} · ${c.patient_name} · ${c.provider_name} · ${c.ars_name} · ${date(c.service_date)}</p></div>
      <div class="toolbar no-print" style="margin:0">
        ${moves.map((t) => html`<button class="btn ${['retirada', 'lista_para_radicar', 'en_validacion'].includes(t.to_code) ? 'primary' : ''}" data-to="${t.to_code}">${CLAIM_MOVE_LABELS[t.to_code] || claimStatus(t.to_code)[0]}</button>`)}
        ${canAudit ? html`<button class="btn primary" id="audit">Auditar expediente</button><button class="btn" id="preaudit-agent">Preauditoría asistida</button>` : ''}
        ${c.claim_status === 'pendiente_configuracion' && can('claims.recheck', role) ? html`<button class="btn" id="recheck">Volver a buscar contrato</button>` : ''}
        ${can('claims.override', role) ? html`<button class="btn" id="force">Cambio excepcional…</button>` : ''}
        ${canResubmit ? html`<button class="btn primary" id="resubmit">Reenviar en radicación complementaria</button>` : ''}
        ${staff && c.billing_channel === 'directo' ? html`<button class="btn" id="setBillingViaClinica" title="Marcar que la clínica cobra a la ARS por el médico">Cobro vía clínica</button>` : ''}
        ${staff && c.billing_channel === 'via_clinica' ? html`<button class="btn" id="revertBillingDirecto" title="Revertir al flujo directo médico → ARS">Revertir a cobro directo</button>` : ''}
        <button class="btn" id="print">Imprimir</button>
      </div></div>

    ${can('claims.edit', role) && !ctx.viewAs && !viewAsState.active
      ? html`<details id="claimCorrections" class="card no-print"></details>` : ''}
    <div id="preaudit-agent-result" aria-live="polite"></div>
    ${c.claim_status === 'pendiente_configuracion' ? html`<div class="note bad">Este servicio no está contratado para ${c.provider_name} con ${c.ars_name} en la fecha del servicio. Configure la tarifa en ${lnk('#/contratos', role, 'Tarifario contractual')} y pulse “Volver a buscar contrato”, o autorice la excepción.</div>` : ''}
    ${pendingDisc ? html`<div class="note warn">Diferencia tarifaria pendiente de autorizar: registrado ${money(pendingDisc.registered_amount)} vs. contrato ${money(pendingDisc.tariff_amount)} (${money(pendingDisc.diff_amount)}).
      ${can('claims.discrepancy', role) ? html` <button class="btn" data-decide="${pendingDisc.id}">Decidir</button>` : ''}
      ${canCorrectTariff ? html` <button type="button" class="btn" data-correct-tariff title="Si el error está en la tarifa del contrato y no en el monto registrado">Corregir tarifa</button>` : ''}</div>` : ''}

    <div class="grid two">
      <div class="card"><h2>¿Dónde está y quién la tiene?</h2>
        ${kv([['Ubicación actual', html`<b>${c.location_name || '—'}</b>`], ['Responsable', html`<b>${c.custodian_name || 'Sin responsable asignado'}</b>`],
          ['Estado', html`<span class="pill ${cls}">${lbl}</span>${c.billing_channel === 'via_clinica' ? html`<span class="pill" style="background:var(--info-bg,#e0f0ff);color:var(--info,#0066cc);font-size:0.72rem;margin-left:4px" title="La clínica cobra a la ARS por el médico">Vía clínica</span>` : ''} desde ${dateTime(c.status_changed_at)}`],
          ['Avance', html`<div style="display:flex;align-items:center;gap:8px"><div class="ac-progress" style="flex:1;min-width:80px" role="progressbar" aria-valuenow="${c.avance ?? 0}" aria-valuemin="0" aria-valuemax="100" aria-label="Avance ${c.avance ?? 0}%"><div style="width:${c.avance ?? 0}%;background:${(c.avance ?? 0) >= 100 ? 'var(--ok)' : (c.avance ?? 0) >= 68 ? 'var(--info,#3b82f6)' : (c.avance ?? 0) >= 45 ? 'var(--warning,#f59e0b)' : 'var(--ok)'}"></div></div><b>${c.avance ?? 0}%</b></div>`],
          ['Última acción', c.last_action ? html`${c.last_action}<div class="small muted">${dateTime(c.last_action_at)}</div>` : ''],
          ['Próximo paso', html`<b>${c.next_step}</b>`], ['¿Fue validada?', lastAudit ? html`${lastAudit.result === 'validada' ? '✓ Sí' : '✕ Con inconsistencia'} · ${who(lastAudit.auditor_id)} · ${dateTime(lastAudit.audited_at)}` : 'No'],
          ['¿Fue radicada?', radicada ? html`Sí · lote ${lnk(`#/radicaciones/${c.submission_id}`, role, c.submission_folio, 'mono')}` : html`No · lote ${lnk(`#/radicaciones/${c.submission_id}`, role, c.submission_folio, 'mono')}`]])}
      </div>
      <div class="card"><h2>Servicio, códigos y contrato aplicado</h2>
        ${contentEditable ? html`<p class="no-print"><button type="button" class="btn primary" data-edit-claim>Editar servicio, cantidad y monto</button></p>` : html`<p class="small muted">Edición no disponible para el estado actual o los permisos de tu perfil.</p>`}
        ${canCorrectTariff ? html`<p class="no-print"><button type="button" class="btn" data-correct-tariff>Corregir tarifa del contrato</button> <span class="small muted">Solo Super Admin y Administrador. Recalcula las reclamaciones no radicadas.</span></p>` : ''}
        ${kv([['Servicio', c.service_name], ['Código SIMON', c.simon ? html`<span class="mono">${c.simon}</span>` : ''], ['Código CUPS', c.cups ? html`<span class="mono">${c.cups}</span>` : ''],
          ['Código interno', c.internal_code ? html`<span class="mono">${c.internal_code}</span>` : ''],
          ['Tarifa contratada en la fecha', c.contracted ? html`<b>${money(c.tariff_amount)}</b>` : html`<span class="pill bad">No contratado</span>${c.contract_override_reason ? html`<div class="small">Excepción: ${c.contract_override_reason}</div>` : ''}`],
          ['Vigencia aplicada', c.tariff_valid_from ? `${date(c.tariff_valid_from)} – ${c.tariff_valid_to ? date(c.tariff_valid_to) : 'abierta'}` : ''], ['Contrato', c.contract_ref],
          ['Cantidad × unitario', `${c.quantity} × ${money(c.unit_amount)}`], ['Monto reclamado', html`<b>${money(c.claimed)}</b>`]])}
        <p class="small muted">SIMON, CUPS y contrato se obtienen del servicio seleccionado. La tarifa aplicada no se modifica manualmente; un cambio posterior del catálogo no altera esta fotografía; solo una corrección autorizada de la tarifa (Super Admin o Administrador) recalcula las reclamaciones no radicadas.</p>
      </div>
    </div>

    <div class="grid two" style="margin-top:14px">
      <div class="card"><h2>Paciente y registro</h2>
        ${contentEditable ? html`<p class="no-print"><button type="button" class="btn" data-edit-claim>Editar datos de la reclamación</button></p>` : ''}
        ${kv([['Paciente', c.patient_name], ['NSS / afiliado', c.member_number], ['Cédula', c.patient_doc], ['Autorización', html`${c.authorization_number ? html`<span class="mono">${c.authorization_number}</span>` : html`<span class="muted">Sin registrar</span>`}${authorizationEditable ? html` <button type="button" class="btn sm" id="editAuthorization">${c.authorization_number ? 'Corregir autorización' : 'Registrar autorización'}</button> <button type="button" class="btn sm" id="authorizationHistory">Historial de autorización</button>` : ''}`],
          ['Fecha de la autorización', html`${c.authorization_date ? date(c.authorization_date) : html`<span class="muted">sin registrar</span>`}${['pendiente_configuracion', 'capturada', 'pendiente_retiro', 'retirada', 'en_validacion', 'con_inconsistencia', 'validada', 'lista_para_radicar'].includes(c.claim_status) && can('claims.capture', role) && !ctx.viewAs && !viewAsState.active ? html` <button class="btn sm" id="authDate" type="button">${c.authorization_date ? 'Corregir' : 'Registrar'}</button>` : ''}`],
          ['Fecha del servicio', html`${date(c.service_date)}${can('claims.edit', role) && !ctx.viewAs && !viewAsState.active
            ? html` <button type="button" class="btn sm no-print" id="editServiceDate">${dateEditable ? 'Corregir fecha del servicio' : 'Revisar fecha bloqueada'}</button>` : ''}`], ['Modalidad', c.care_mode ? careMode(c.care_mode) : ''], ['Centro / clínica', c.clinic_name],
          ['Médico', c.provider_name], ...(staff ? [['Cliente', c.client_name]] : []), ['ARS', c.ars_name],
          ['Canal de cobro', c.billing_channel === 'via_clinica' ? html`<span class="pill" style="background:var(--info-bg,#e0f0ff);color:var(--info,#0066cc)">Vía clínica</span> — la clínica cobra a la ARS por el médico` : 'Directo — el médico cobra directamente a la ARS'],
          ['Registrada por', html`${c.created_by_name || who(c.created_by)} · ${dateTime(c.created_at)}`], ['Última modificación', html`${who(c.updated_by)} · ${dateTime(c.updated_at)}`]])}
      </div>
      <div class="card"><h2>Revisión automática${checks ? html` · ${checks.ok ? html`<span class="pill ok">Lista</span>` : html`<span class="pill bad">Con pendientes</span>`}` : ''}</h2>
        ${checks ? html`<div class="list">${CHECKS.map(([k, label, inverse]) => { const good = inverse ? !checks[k] : !!checks[k]; return html`<div class="li"><span aria-hidden="true" style="font-weight:700;color:${good ? 'var(--ok)' : 'var(--bad)'}">${good ? '✓' : '✕'}</span><div class="b"><div class="t1">${label}</div>${k === 'docs' && !good ? html`<div class="t2">Faltan: ${(checks.missing_documents || []).join(', ')}</div>` : ''}</div><span class="sr-only">${good ? 'Cumple' : 'No cumple'}</span></div>`; })}</div>
          <p class="small muted">El detalle de documentos está en el <a href="#dossier">Expediente</a>.</p>` : html`<p class="small muted">No disponible.</p>`}
      </div>
    </div>

    <div class="card" id="dossier" style="margin-top:14px"></div>

    ${showMoney ? html`<div class="card" style="margin-top:14px"><h2>Resultado financiero de esta reclamación</h2>
      <div class="grid kpis">
        <div class="kpi"><div class="l">Reclamado</div><div class="v">${money(c.claimed)}</div></div>
        <div class="kpi"><div class="l">Reconocido</div><div class="v">${money(c.recognized)}</div><div class="h">Reclamado menos glosa aceptada</div></div>
        <div class="kpi"><div class="l">Pagado</div><div class="v">${money(c.paid)}</div><div class="h">${c.last_paid_on ? `Último pago ${date(c.last_paid_on)}` : 'Sin pagos'}${c.payment_refs ? ` · Ref. ${c.payment_refs}` : ''}</div></div>
        <div class="kpi"><div class="l">Glosado</div><div class="v" style="${Number(c.glosado) ? 'color:var(--bad)' : ''}">${money(c.glosado)}</div><div class="h">${c.glosa_reason || 'Sin glosa'}${Number(c.recovered) ? ` · recuperado ${money(c.recovered)}` : ''}</div></div>
        <div class="kpi"><div class="l">Saldo pendiente</div><div class="v">${radicada ? money(c.balance) : '—'}</div></div>
      </div>
      <div class="grid two" style="margin-top:10px">
        <div><h3 class="small">Reparto de pagos</h3>${pays.length ? html`<div class="list">${pays.map((p) => html`<div class="li" style="${p.superseded_at ? 'opacity:.55' : ''}"><div class="b">
          <div class="t1">${money(p.amount)} · ${p.method === 'automatico' ? 'Reparto proporcional' : p.method === 'manual' ? 'Ajuste manual' : 'Migrado'}${p.superseded_at ? ' · reemplazado' : ''}</div>
          <div class="t2">${date(p.payments?.paid_on)} · Ref. <span class="mono">${p.payments?.reference || '—'}</span>${p.reason ? ` · ${p.reason}` : ''}</div></div></div>`)}</div>` : html`<p class="small muted">Sin pagos aplicados.</p>`}</div>
        <div><h3 class="small">Glosas</h3>${glosas.length ? html`<div class="list">${glosas.map((g) => html`<div class="li"><div class="b"><div class="t1">${lnk(`#/glosas/${g.glosa_id}`, role, `${money(g.amount)} · ${g.glosa_reasons?.name || g.reason_code}`)}</div>
          <div class="t2">Notificada ${date(g.glosas?.notified_on)} · aceptada ${money(g.accepted_amount)} · recuperada ${money(g.recovered_amount)}</div></div></div>`)}</div>` : html`<p class="small muted">Sin glosas.</p>`}</div>
      </div></div>` : ''}

    <div class="grid two" style="margin-top:14px">
      <div class="card"><h2>Auditorías · ${audits.length}</h2>${audits.length ? html`<div class="list">${audits.map((a) => html`<div class="li"><div class="b">
        <div class="t1"><span class="pill ${a.result === 'validada' ? 'ok' : 'bad'}">${a.result === 'validada' ? 'Validada' : 'Con inconsistencia'}</span> ${who(a.auditor_id)} · ${dateTime(a.audited_at)}</div>
        ${a.observations ? html`<div class="t2">${a.observations}</div>` : ''}${a.errors?.length ? html`<div class="t2">Errores: ${a.errors.join('; ')}</div>` : ''}
        ${a.missing_documents?.length ? html`<div class="t2">Faltan: ${a.missing_documents.join(', ')}</div>` : ''}${a.corrections ? html`<div class="t2">Corregir: ${a.corrections}</div>` : ''}</div></div>`)}</div>` : html`<p class="small muted">Aún no se ha auditado.</p>`}
        ${discs.length ? html`<h3 class="small" style="margin-top:12px">Diferencias tarifarias</h3><div class="list">${discs.map((d) => html`<div class="li"><div class="b">
          <div class="t1"><span class="pill ${DISCREPANCY_STATUS[d.status]?.[1] || ''}">${DISCREPANCY_STATUS[d.status]?.[0] || d.status}</span> ${money(d.registered_amount)} vs. ${money(d.tariff_amount)} (${money(d.diff_amount)} · ${d.diff_pct ?? '—'} %)</div>
          <div class="t2">${d.reason || ''} · ${who(d.created_by)} ${dateTime(d.created_at)}${d.decided_at ? ` · decidió ${who(d.decided_by)} ${dateTime(d.decided_at)}: ${d.decision_note}` : ''}</div></div>
          ${d.status === 'pendiente' && can('claims.discrepancy', role) ? html`<button class="btn" data-decide="${d.id}">Decidir</button>` : ''}</div>`)}</div>` : ''}
      </div>
      <div class="card"><h2>¿Qué ocurrió? · historial</h2><div class="list timeline">${hist.map((h) => html`<div class="li"><div class="b">
        <div class="t1">${h.from_status ? `${claimStatus(h.from_status)[0]} → ` : ''}<b>${claimStatus(h.to_status)[0]}</b>${h.is_override ? html` <span class="pill warn">Excepción</span>` : ''}</div>
        <div class="t2">${dateTime(h.changed_at)} · ${who(h.changed_by)}${h.to_location ? ` · ${locs.find((l) => l.code === h.to_location)?.name || h.to_location}` : ''}${h.custodian_label ? ` · responsable: ${h.custodian_label}` : ''}</div>
        ${h.comment ? html`<div class="t2">${h.comment}</div>` : ''}</div></div>`)}</div></div>
    </div>
    ${timeline.length ? html`<div class="card" style="margin-top:14px"><h2>Línea de tiempo · ${timeline.filter((t) => t.done_at).length} de 14 hitos</h2>
      <p class="small muted">Días entre hitos y desde la captura. Los hitos que no ocurrieron (por ejemplo, sin glosa) quedan en blanco.</p>
      <div class="table-wrap"><table class="t"><thead><tr><th>#</th><th>Hito</th><th>Fecha</th><th class="n">Días desde el anterior</th><th class="n">Días desde la captura</th></tr></thead><tbody>
      ${timeline.map((t) => html`<tr style="${t.done_at ? '' : 'opacity:.5'}"><td>${t.step}</td><td>${t.done_at ? '✓ ' : '○ '}${t.label}</td><td>${t.done_at ? dateTime(t.done_at) : '—'}</td>
        <td class="n">${t.days_from_prev ?? '—'}</td><td class="n">${t.days_from_start ?? '—'}</td></tr>`)}</tbody></table></div>
      ${resubs.length ? html`<h3 class="small" style="margin-top:12px">Reenvíos</h3><div class="list">${resubs.map((r) => html`<div class="li"><div class="b"><div class="t1">De ${lnk(`#/radicaciones/${r.from?.id}`, role, r.from?.folio, 'mono')} a ${lnk(`#/radicaciones/${r.to?.id}`, role, r.to?.folio, 'mono')} · ${dateTime(r.created_at)}</div><div class="t2">${r.reason}</div></div></div>`)}</div>` : ''}
    </div>` : ''}`);
    bind(mayEdit, dateEditable);
  }

  // El centro usa únicamente acciones habilitadas en la ficha. Los borradores
  // nunca incluyen los valores del campo ni se envían o persisten.
  function bindCorrections(c, dateEditable) {
    const center = $('#claimCorrections', box);
    if (!center) return;
    const active = () => box.isConnected && S.c === c && ctx.role === role
      && !ctx.viewAs && !viewAsState.active && can('claims.edit', role);
    const fields = [
      ['date', 'Fecha del servicio', '#editServiceDate', dateEditable ? 'Editar' : 'Revisar'],
      ['authorization', 'Número de autorización', '#editAuthorization'],
      ['authorization-date', 'Fecha de autorización', '#authDate'],
      ['service', 'Servicio, cantidad y monto', '[data-edit-claim]'],
      ['member', 'Paciente y afiliación', '[data-edit-claim]'],
      ['provider', 'Médico o ARS'],
      ['center', 'Centro o modalidad']
    ];
    const actions = fields.map(([key, label, selector, action = 'Editar']) => ({
      key, label, action, target: selector && $(selector, box)
    }));
    paint(center, html`<summary>Centro de correcciones</summary>
      <div class="cc-body">
        <p class="small muted">Elige el dato que necesitas corregir. Si no puedes editarlo aquí, prepara un borrador para Facturación.</p>
        <div class="cc-fields">${actions.map(({key, label, action, target}) => html`
          <button class="btn" type="button" data-correction="${key}">
            <span>${label}</span><span class="pill ${target ? 'ok' : 'info'}">${target ? action : 'Borrador'}</span>
          </button>`)}</div>
        <div class="cc-draft" hidden>
          <label for="correctionDraft"><b>Solicitud de revisión</b></label>
          <textarea class="input" id="correctionDraft" rows="5" readonly></textarea>
          <button type="button" class="btn" id="copyCorrection">Copiar borrador</button>
          <p role="status" class="small muted"></p>
        </div>
      </div>`);
    const draftBox = $('.cc-draft', center);
    const draft = $('#correctionDraft', center);
    const status = $('[role="status"]', draftBox);
    const buttons = [...center.querySelectorAll('[data-correction]')];
    buttons.forEach((button, index) => {
      const {target, label} = actions[index];
      button.addEventListener('click', () => {
        if (!active()) return;
        buttons.forEach(b => b.removeAttribute('aria-pressed'));
        draftBox.hidden = true;
        draft.value = '';
        if (target) {
          if (target.isConnected && !target.disabled) target.click();
          return;
        }
        button.setAttribute('aria-pressed', 'true');
        draft.value = `Solicito revisar la reclamación ${c.folio}. Campo: ${label}. Verificar el soporte en el expediente autorizado antes de efectuar cualquier cambio.`;
        status.textContent = 'Borrador local. No se ha enviado ni modificado la reclamación.';
        draftBox.hidden = false;
        draft.focus();
      });
    });
    $('#copyCorrection', center).addEventListener('click', async () => {
      const text = draft.value;
      if (!active() || !text || draftBox.hidden) return;
      try {
        await navigator.clipboard.writeText(text);
        if (active() && draft.value === text) status.textContent = 'Copiado. Compártelo solo por el canal interno autorizado.';
      } catch {
        if (!active() || draft.value !== text) return;
        draft.focus();
        draft.select();
        status.textContent = 'Copia manualmente el texto seleccionado.';
      }
    });
  }

  function bind(mayEdit, dateEditable) {
    bindCorrections(S.c, dateEditable);
    const { c, locs, trans } = S;
    renderDossier($('#dossier', box), c, role, refresh);
    $('#editServiceDate', box)?.addEventListener('click', event => busy(event.currentTarget, async () => {
      try {
        const { serviceDateDialog } = await import('./claim-service-date.js');
        const changed = await serviceDateDialog({ claim: c, sub: S.sub, editable: dateEditable,
          stillAllowed: (line, lot) => box.isConnected && S.c === c && mayEdit(line, lot) });
        if (changed) { toast('Fecha del servicio actualizada.', 'ok'); await refresh(); }
      } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-edit-claim]').forEach(button => button.addEventListener('click', () => busy(button, async () => {
      try {
        const [sub, line] = await Promise.all([getSubmission(c.submission_id), getLine(id)]);
        if (!box.isConnected || S.c !== c || !sub || !line || line.id !== id || sub.id !== c.submission_id || line.submission_id !== sub.id || !mayEdit(line, sub)) throw new Error('La reclamación cambió o ya no está disponible. Actualiza la ficha.');
        const { lineDialog } = await import('./submission-dialogs.js');
        if (await lineDialog(sub, line)) { toast('Reclamación actualizada; cambio registrado en bitácora.', 'ok'); await refresh(); }
      } catch (err) { toast(friendlyError(err), 'bad'); }
    })));
    box.querySelectorAll('[data-to]').forEach((b) => b.addEventListener('click', async () => {
      const { moveDialog } = await import('./claim-dialogs.js');
      try { const n = await moveDialog([id], b.dataset.to, { role, transitions: trans, locations: locs, from: c.claim_status }); if (n != null) { toast('Reclamación actualizada', 'ok'); refresh(); } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    $('#editAuthorization', box)?.addEventListener('click', (event) => busy(event.currentTarget, async () => {
      const { editClaimAuthorization } = await import('./claim-authorization.js');
      if (await editClaimAuthorization(c, { role, viewAs: ctx.viewAs })) await refresh();
    }).catch((error) => toast(friendlyError(error), 'bad')));
    $('#authorizationHistory', box)?.addEventListener('click', (event) => busy(event.currentTarget, async () => {
      const { showClaimAuthorizationHistory } = await import('./claim-authorization.js');
      await showClaimAuthorizationHistory(c, { role, viewAs: ctx.viewAs });
    }).catch((error) => toast(friendlyError(error), 'bad')));
    $('#authDate', box)?.addEventListener('click', async () => {   // 1.7 · B2
      const { formDialog, fieldError } = await import('../utils/ui.js');
      try {
        const ok = await formDialog({ title: 'Fecha de la autorización', submitLabel: 'Guardar',
          body: html`<div class="field"><label for="ad_d">Fecha en que la ARS autorizó el servicio *</label><input id="ad_d" name="d" type="date" max="${new Date().toISOString().slice(0, 10)}" value="${c.authorization_date || ''}"><span class="hint">Trabajo de hoy avisa a los 150 días si no se ha radicado (la ARS depura a los 180).</span></div>`,
          onSubmit: async (d, f) => { if (!d.d) { fieldError(f.elements.d, 'Indique la fecha'); return false; } const { setClaimAuthorizationDate } = await import('../services/consultorio.js'); return setClaimAuthorizationDate(id, d.d); } });
        if (ok) { toast('Fecha de autorización guardada', 'ok'); refresh(); }
      } catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#preaudit-agent', box)?.addEventListener('click', async (event) => {
      const button = event.currentTarget;
      const output = $('#preaudit-agent-result', box);
      button.disabled = true;
      paint(output, html`<div class="note">Consultando reglas y coincidencias…</div>`);
      try {
        const report = await runClaimPreaudit(S.c);
        const label = report.decision === 'correction_required' ? 'Correcciones necesarias' : 'Revisión humana requerida';
        paint(output, html`<div class="card" style="margin:12px 0"><h3>Preauditoría asistida · ${report.isDemo ? 'DEMO' : 'REAL'}</h3>
          <p class="note ${report.decision === 'correction_required' ? 'bad' : 'warn'}">${label}. Este análisis no autoriza radicación ni verifica cobertura ARS.</p>
          <ul>${report.checks.map((check) => html`<li><b>${check.status === 'pass' ? '✓' : check.status === 'block' ? '✕' : '…'} ${check.code}</b>: ${check.detail}</li>`)}</ul>
          <p class="small muted">Resultado solo de lectura, no guardado como auditoría formal. Las comprobaciones externas pendientes requieren evidencia y validación por personal autorizado.</p></div>`);
      } catch (err) {
        paint(output, html`<div class="note bad">No fue posible completar la preauditoría: ${friendlyError(err)}. No se registró aprobación.</div>`);
      } finally { button.disabled = false; }
    });

    $('#audit', box)?.addEventListener('click', async () => {
      const { auditDialog } = await import('./claim-dialogs.js');
      try { const n = await auditDialog([id], { missing: S.checks?.missing_documents || [] }); if (n != null) { toast('Auditoría registrada', 'ok'); refresh(); } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
    box.querySelectorAll('[data-decide]').forEach((b) => b.addEventListener('click', async () => {
      const { decideDialog } = await import('./claim-dialogs.js');
      const d = S.discs.find((x) => x.id === b.dataset.decide);
      try { if (await decideDialog(d)) { toast('Decisión registrada', 'ok'); refresh(); } } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    box.querySelectorAll('[data-correct-tariff]').forEach((b) => b.addEventListener('click', async () => {
      try {
        const line = await getLine(id);
        if (!line?.tariff_id) { toast('Esta reclamación no tiene una tarifa asociada que corregir.', 'bad'); return; }
        const { correctTariffDialog } = await import('./tariff-correction.js');
        const r = await correctTariffDialog(line.tariff_id);
        if (r) { toast(r.omitidas ? `Tarifa corregida. ${r.omitidas} reclamación(es) no se pudieron recalcular: revíselas.` : 'Tarifa corregida y reclamaciones recalculadas', r.omitidas ? 'bad' : 'ok'); refresh(); }
      } catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    $('#recheck', box)?.addEventListener('click', (e) => busy(e.currentTarget, async () => {
      try { const r = await recheckContract(id); toast(r.contracted ? `Contrato encontrado: tarifa ${money(r.tariff_amount)}` : 'Sigue sin contrato vigente para esa fecha', r.contracted ? 'ok' : 'bad'); refresh(); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    $('#force', box)?.addEventListener('click', async () => {
      const { formDialog, opt } = await import('../utils/ui.js');
      const { CLAIM_STATUS } = await import('../utils/constants.js');
      const to = await formDialog({ title: 'Cambio excepcional de estado', submitLabel: 'Continuar',
        body: html`<p class="small">Solo para corregir errores del proceso. Radicada y los estados financieros no se asignan manualmente; Validada se registra con “Auditar expediente”.</p>
          <div class="field"><label for="fx">Nuevo estado</label><select id="fx" name="to">${Object.entries(CLAIM_STATUS).filter(([k]) => !['radicada', 'pagada', 'pago_parcial', 'glosada', 'validada', 'con_inconsistencia', c.claim_status].includes(k)).map(([k, [l]]) => opt(k, l))}${opt('archive_duplicate', 'Duplicado')}</select></div>`,
        onSubmit: async (d) => d.to });
      if (!to) return;
      if (to === 'archive_duplicate') {
        const { fieldError } = await import('../utils/ui.js');
        const archived = await formDialog({
          title: 'Archivar reclamación como duplicado', submitLabel: 'Archivar duplicado',
          body: html`<p>El folio ${c.folio} saldrá del registro del médico y de la radicación. Se conserva una copia en el archivo interno.</p>
            <div class="field"><label for="duplicate-reason">Motivo *</label>
              <textarea id="duplicate-reason" name="reason" maxlength="500" rows="3" placeholder="Indica el folio que se conserva y la evidencia de la duplicidad."></textarea></div>`,
          onSubmit: async (data, form) => {
            const reason = data.reason.trim();
            if (reason.length < 10) {
              fieldError(form.elements.reason, 'Escribe un motivo de al menos 10 caracteres.');
              return false;
            }
            return archiveDuplicateClaim(id, reason);
          }
        });
        if (archived) {
          toast('Reclamación archivada como duplicado', 'ok');
          location.hash = '#/reclamaciones';
        }
        return;
      }
      const { moveDialog } = await import('./claim-dialogs.js');
      try { const n = await moveDialog([id], to, { role: '__override__', transitions: trans, locations: locs, from: c.claim_status }); if (n != null) { toast('Cambio registrado como excepción', 'ok'); refresh(); } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
    $('#print', box)?.addEventListener('click', () => window.print());
    $('#resubmit', box)?.addEventListener('click', async () => {
      const { resubmitDialog } = await import('./claim-dialogs.js');
      try { const sub = await resubmitDialog([id], c.submission_folio); if (sub) { toast('Radicación complementaria creada', 'ok'); location.hash = `#/radicaciones/${sub}`; } }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });

    $('#setBillingViaClinica', box)?.addEventListener('click', (e) => busy(e.currentTarget, async () => {
      if (!confirm('¿Marcar esta reclamación como cobro vía clínica?\n\nLa clínica cobrará a la ARS por el médico. SoFa registra la reclamación pero no la radica.')) return;
      try { await setBillingChannelViaClinica(id); toast('Canal de cobro cambiado a vía clínica', 'ok'); refresh(); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
    $('#revertBillingDirecto', box)?.addEventListener('click', (e) => busy(e.currentTarget, async () => {
      if (!confirm('¿Revertir esta reclamación al flujo directo?\n\nEl médico cobrará directamente a la ARS.')) return;
      try { await revertBillingChannelToDirecto(id); toast('Canal de cobro revertido a directo', 'ok'); refresh(); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    }));
  }

  refresh();
}
