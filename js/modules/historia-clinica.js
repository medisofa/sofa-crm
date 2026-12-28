/** SOFA · 2.0 · Iteración 29 · Historia clínica.
 *  Solo el Médico del consultorio lee y escribe. La Secretaria y el personal de SOFA no ven datos clínicos;
 *  el Super Admin solo con «acceso de emergencia» (motivo obligatorio, 60 min, solo lectura, queda en la bitácora).
 *  Todo pasa por funciones de la base (110_historia_clinica.sql): cifrado, firma con huella, adendas y bitácora.
 *  La pantalla se bloquea sola tras 5 minutos sin uso y no guarda datos clínicos en el navegador. */
import { rpc, supabase, providerOptions, clientOptions, clientName, h, fmtDate, note, guarded, table } from '../services/iter18.js';
import { confirmDialog, friendlyError } from '../utils/ui.js';
import { mfaState, verifyStep } from './seguridad.js';
import { orderForm, ordersList, printOrder } from './hc-ordenes.js';
import { pii } from '../utils/view-as-state.js';   // 5.34.0 · difumina PII del paciente en modo soporte
import { computeAll, needsWho, loadWho } from '../utils/antropometria.js';   // HC nutrición · IMC, ICT, bioimpedancia, puntaje Z

const LOCK_MS = 5 * 60 * 1000;
const KIND = { historia_externa: 'Historia de otro sistema', resultado: 'Resultado', imagen: 'Imagen', otro: 'Otro' };
const CONSENT = { tratamiento_datos: 'Tratamiento de datos de salud', compartir_ars: 'Compartir con la ARS', telemedicina: 'Telemedicina' };
const METHOD = { firma_papel: 'Firma en papel', firma_digital: 'Firma digital', verbal_con_testigo: 'Verbal con testigo' };
const SECTION = { S: 'Subjetivo', O: 'Objetivo', A: 'Evaluación', P: 'Plan' };
const fmtTs = (iso) => (iso ? new Date(iso).toLocaleString('es-DO', { dateStyle: 'short', timeStyle: 'short' }) : '—');

export async function render(root, ctx = {}) {
  let lockTimer = null; let alive = true;
  const stopLock = () => { alive = false; clearTimeout(lockTimer); ['click', 'keydown', 'pointermove'].forEach((ev) => root.removeEventListener(ev, bump)); window.removeEventListener('hashchange', stopLock); };
  const bump = () => { if (!alive) return; clearTimeout(lockTimer); lockTimer = setTimeout(lock, LOCK_MS); };
  function lock(manual = false) {
    root.replaceChildren(h('div', { class: 'hc-locked' }, h('h2', {}, 'Historia clínica bloqueada'),
      h('p', {}, manual ? 'Se ocultó la historia para proteger los datos del paciente.' : 'Se ocultó por 5 minutos sin uso, para proteger los datos del paciente.'),
      h('button', { class: 'i18-btn', type: 'button', onclick: () => { stopLock(); render(root, ctx); } }, 'Continuar')));
    stopLock();
  }
  ['click', 'keydown', 'pointermove'].forEach((ev) => root.addEventListener(ev, bump, { passive: true }));
  window.addEventListener('hashchange', stopLock);
  bump();

  root.replaceChildren();
  const top = h('div', { 'aria-live': 'polite' });
  const body = h('div');
  const hide = h('button', { type: 'button', class: 'hc-mobile-only', onclick: () => {
    if (body.querySelector('form, .hc-form, textarea') && !window.confirm('Al bloquear la historia perderás los cambios sin guardar. ¿Continuar?')) return;
    lock(true);
  } }, 'Bloquear');
  root.append(h('div', { class: 'hc-title' }, h('h2', {}, 'Historia clínica'), hide), top, body);

  const isSA = ctx.role === 'super_admin';
  const list = await guarded(top, () => (isSA ? clientOptions() : providerOptions()));
  if (!list) return;
  const orgs = isSA ? list.map((c) => [c.id, clientName(c)]) : [...new Map(list.map((p) => [p.organization_id, p.full_name])).entries()];
  if (!orgs.length) { top.replaceChildren(note('No tiene consultorios asignados. Pida al Administrador que le asigne uno.')); return; }
  const templates = await guarded(top, () => rpc('clinical_templates_list'));
  if (!templates) return;
  const tplByCode = Object.fromEntries(templates.map((t) => [t.code, t]));

  const orgSel = h('select', { id: 'hc-org' }, orgs.map(([id, name]) => h('option', { value: id }, name)));
  orgSel.addEventListener('change', () => openOrg());
  // Super Admin: vista previa de las plantillas con un paciente de ejemplo (no lee historias reales).
  const previewBtn = isSA ? h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: async () => {
    const { templatePreview } = await import('./hc-vista-previa.js');
    body.replaceChildren(h('div', { class: 'i18-actions' }, h('button', { class: 'i18-link', type: 'button', onclick: () => openOrg() }, '← Volver al consultorio')));
    const box = h('div'); body.append(box); templatePreview(box, templates);
  } }, 'Vista previa de plantillas') : '';
  top.replaceChildren(h('div', { class: 'i18-bar' }, orgs.length > 1 ? h('label', { for: 'hc-org' }, 'Consultorio', orgSel) : '', previewBtn));
  await openOrg();

  async function openOrg() {
    const org = orgSel.value;
    body.replaceChildren();
    const st = await guarded(body, () => rpc('clinical_status', { p_org: org }));
    if (!st) return;
    if (st.mode === 'desactivada') {
      body.replaceChildren(note('La historia clínica todavía no está activada en este consultorio. La activa el Super Admin en «Historia clínica: control».'));
      return;
    }
    if (!st.role && isSA) { accessForm(org); return; }
    if (!st.role) { body.replaceChildren(note('Sin acceso a la historia clínica: solo el médico del consultorio la consulta.', 'error')); return; }
    if (st.require_mfa && st.aal !== 'aal2') { await mfaGate(); return; }

    const banners = [];
    if (st.role === 'medico') {
      const pend = await pendingPanel(org); if (pend) banners.push(pend);
      const active = await activePanel(org); if (active) banners.push(active);
    }
    if (st.mode === 'prueba') banners.push(h('div', { class: 'hc-banner prueba', role: 'status' }, 'MODO PRUEBA · Use solo pacientes ficticios. No registre datos reales hasta la revisión legal.'));
    if (st.role === 'emergencia') banners.push(h('div', { class: 'hc-banner emergencia', role: 'status' }, `ACCESO DE EMERGENCIA · Solo lectura hasta las ${fmtTs(st.emergency_until)}. Todo queda en la bitácora que ve el médico.`));

    const q = h('input', { id: 'hc-q', type: 'search', placeholder: 'Nombre, cédula o afiliado' });
    const results = h('div', { class: 'hc-results', 'aria-live': 'polite' });
    const main = h('div', { 'aria-live': 'polite' }, note('Busque un paciente para abrir su historia.'));
    const logBtn = st.can_write ? h('div', { class: 'hc-side' }, h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => accessLog(org, main) }, '¿Quién vio mis historias?'),
      h('p', { class: 'i18-sub' }, '¿Trae historias de otro sistema? SOFA se las importa: envíe el archivo a su contacto en SOFA.')) : '';
    const searchToggle = h('button', { class: 'hc-mobile-only hc-search-toggle', type: 'button',
      'aria-expanded': 'true', 'aria-controls': 'hc-search', onclick: () => {
        const expand = searchToggle.getAttribute('aria-expanded') !== 'true';
        searchToggle.setAttribute('aria-expanded', String(expand));
        if (expand) q.focus();
      } }, 'Buscar paciente y ver accesos');
    body.replaceChildren(...banners, h('div', { class: 'hc-layout' }, searchToggle,
      h('aside', { class: 'hc-side', id: 'hc-search' }, h('label', { for: 'hc-q' }, 'Buscar paciente'), q, results, logBtn),
      main));
    async function search() {
      const rows = await guarded(results, () => rpc('search_patients', { p_org: org, p_q: q.value }));
      if (!rows) return;
      results.replaceChildren(...(rows.length ? rows.map((r) => h('button', { type: 'button', 'aria-pressed': 'false', onclick: (e) => {
        results.querySelectorAll('button').forEach((b) => b.setAttribute('aria-pressed', 'false'));
        e.currentTarget.setAttribute('aria-pressed', 'true');
        searchToggle.setAttribute('aria-expanded', 'false');
        if (searchToggle.offsetWidth) searchToggle.focus();
        openPatient(r.id, main, st);
      } }, pii(r.name), h('div', { class: 'i18-sub' }, r.doc || r.member ? pii(r.doc || r.member) : ''))) : [note('Sin resultados. Si es nuevo, créelo en «Pacientes».')]));
    }
    q.addEventListener('keydown', (e) => { if (e.key === 'Enter') search(); });
    q.addEventListener('input', () => { clearTimeout(q._t); if (q.value.trim().length >= 2) q._t = setTimeout(search, 350); });
    q.focus();
  }

  async function mfaGate() {
    let s;
    try { s = await mfaState(); } catch (e) { body.replaceChildren(note(friendlyError(e), 'error')); return; }
    const box = h('div');
    if (!s.factor) {
      body.replaceChildren(note('Este consultorio exige verificación en dos pasos para la historia clínica. Actívela en Mi cuenta › Seguridad y vuelva aquí.', 'error'),
        h('div', { class: 'i18-actions' }, h('a', { class: 'i18-btn', href: '#/seguridad' }, 'Ir a Seguridad')));
      return;
    }
    body.replaceChildren(note('Este consultorio exige el segundo paso. Escriba el código de su app autenticadora.'), box);
    verifyStep(box, s.factor.id, () => openOrg());
  }

  function accessForm(org) {
    // 2.? · Dos caminos para el Super Admin: emergencia inmediata (como antes, sin aprobación, 60 min)
    // o pedir autorización al médico (5/15/30/60 min, no entra hasta que el médico la aprueba).
    const reason = h('textarea', { id: 'hc-reason', rows: '3', maxlength: '500', style: 'width:100%' });
    const go = h('button', { class: 'i18-btn i18-sec', type: 'button' }, 'Pedir acceso de emergencia (60 min, inmediato)');
    const msg = h('div', { 'aria-live': 'polite' });
    go.addEventListener('click', async () => {
      go.disabled = true;
      try { await rpc('clinical_break_glass', { p_org: org, p_reason: reason.value }); openOrg(); }
      catch (e) { msg.replaceChildren(note(friendlyError(e), 'error')); go.disabled = false; }
    });

    const minutes = h('select', { id: 'hc-minutes' }, [5, 15, 30, 60].map((m) => h('option', { value: String(m), ...(m === 15 ? { selected: true } : {}) }, `${m} minutos`)));
    const reason2 = h('input', { id: 'hc-reason2', type: 'text', maxlength: '300', style: 'width:100%', placeholder: 'Motivo' });
    const ask = h('button', { class: 'i18-btn', type: 'button' }, 'Pedir autorización al médico');
    const msg2 = h('div', { 'aria-live': 'polite' });
    ask.addEventListener('click', async () => {
      if (!reason2.value.trim()) { msg2.replaceChildren(note('Escriba el motivo.', 'error')); return; }
      ask.disabled = true;
      try {
        await rpc('clinical_access_request', { p_org: org, p_minutes: Number(minutes.value), p_reason: reason2.value.trim() });
        msg2.replaceChildren(note('Solicitud enviada. El médico la verá al entrar a su Historia clínica y decide si la aprueba. Vuelva a entrar aquí después.', 'ok'));
      } catch (e) { msg2.replaceChildren(note(friendlyError(e), 'error')); }
      ask.disabled = false;
    });

    body.replaceChildren(note('Como Super Admin no ve datos clínicos por su rol normal. Tiene dos caminos de solo lectura:'),
      h('section', { class: 'i18-card' }, h('h4', { style: 'margin-top:0' }, '1 · Pedir autorización al médico (recomendado)'),
        h('p', { class: 'i18-sub' }, 'El médico aprueba o rechaza antes de que usted pueda entrar. Se cierra sola al vencer.'),
        h('div', { class: 'i18-form' }, h('label', { for: 'hc-minutes' }, 'Duración', minutes), h('label', { for: 'hc-reason2' }, 'Motivo', reason2), h('div', {}, ask), msg2)),
      h('section', { class: 'i18-card' }, h('h4', { style: 'margin-top:0' }, '2 · Acceso de emergencia (sin esperar aprobación)'),
        h('p', { class: 'i18-sub' }, 'Solo para una emergencia real: entra de inmediato por 60 minutos. El motivo queda en la bitácora y el médico lo ve apenas entre.'),
        h('div', { class: 'i18-form' }, h('label', { for: 'hc-reason' }, 'Motivo (mínimo 20 caracteres)'), reason, h('div', {}, go), msg)));
  }

  /** El médico ve aquí, al entrar a su Historia clínica, si el Super Admin le pidió acceso y puede aprobarlo o rechazarlo. */
  async function pendingPanel(org) {
    let rows;
    try { rows = await rpc('clinical_access_pending', { p_org: org }); } catch { return null; }
    const pend = (rows || []).filter((r) => r.status === 'pendiente');
    if (!pend.length) return null;
    const box = h('div', { class: 'hc-banner prueba', role: 'alert' });
    const items = pend.map((r) => {
      const yes = h('button', { class: 'i18-btn', type: 'button' }, 'Autorizar');
      const no = h('button', { class: 'i18-btn i18-sec', type: 'button' }, 'Rechazar');
      const line = h('div', { style: 'margin:8px 0;display:flex;gap:8px;align-items:center;flex-wrap:wrap' },
        h('span', {}, `${r.requested_by} pide ver la historia clínica por ${r.duration_minutes} min · "${r.reason}"`), yes, no);
      const respond = async (approve) => {
        yes.disabled = true; no.disabled = true;
        try { await rpc('clinical_access_respond', { p_request: r.id, p_approve: approve }); openOrg(); }
        catch (e) { box.prepend(note(friendlyError(e), 'error')); yes.disabled = false; no.disabled = false; }
      };
      yes.addEventListener('click', () => respond(true)); no.addEventListener('click', () => respond(false));
      return line;
    });
    box.append(h('strong', {}, 'El Super Admin pidió acceso a esta historia clínica:'), ...items);
    return box;
  }

  /** El médico ve aquí los accesos temporales ya aprobados y vigentes, y puede cortarlos antes de que venzan. */
  async function activePanel(org) {
    let rows;
    try { rows = await rpc('clinical_access_active', { p_org: org }); } catch { return null; }
    if (!rows.length) return null;
    const box = h('div', { class: 'hc-banner emergencia', role: 'status' });
    const items = rows.map((r) => {
      const until = new Date(r.expires_at).toLocaleTimeString('es-DO', { hour: '2-digit', minute: '2-digit' });
      const cut = h('button', { class: 'i18-btn i18-sec', type: 'button' }, 'Cortar acceso ahora');
      cut.addEventListener('click', async () => {
        if (!await confirmDialog('Cortar acceso', `${r.user} ya no podrá seguir viendo la historia clínica.`, 'Cortar acceso', true)) return;
        cut.disabled = true;
        try { await rpc('clinical_access_revoke', { p_access: r.id }); openOrg(); }
        catch (e) { box.prepend(note(friendlyError(e), 'error')); cut.disabled = false; }
      });
      return h('div', { style: 'margin:8px 0;display:flex;gap:8px;align-items:center;flex-wrap:wrap' },
        h('span', {}, `${r.user} tiene acceso de lectura hasta las ${until} · "${r.reason}"`), cut);
    });
    box.append(h('strong', {}, 'Acceso temporal activo ahora mismo:'), ...items);
    return box;
  }

  async function openPatient(id, main, st) {
    // Una respuesta tardía nunca debe sustituir la ficha elegida más recientemente.
    const loading = h('div');
    main.replaceChildren(loading);
    const rec = await guarded(loading, () => rpc('clinical_record', { p_patient: id }));
    if (!rec || !alive || !main.contains(loading) || !root.contains(main)) return;
    const w = st.can_write;
    const p = rec.patient;
    st.patient = p;   // edad y sexo para los cálculos de la nota (no sale del navegador)
    const age = p.birth_date ? Math.floor((Date.now() - new Date(p.birth_date)) / 31557600000) : null;
    const pane = h('div', { 'aria-live': 'polite' });
    const actions = h('div', { class: 'i18-actions hc-actions' },
      w ? h('button', { class: 'i18-btn', type: 'button', onclick: () => noteForm(id, null, pane, main, st) }, 'Nueva nota') : '',
      w ? h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => summaryForm(id, rec, pane, main, st) }, 'Resumen clínico') : '',
      w ? h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => consentForm(id, pane, main, st) }, 'Consentimiento') : '',
      w ? h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => orderForm(pane, id, null, rpc, () => openPatient(id, main, st)) }, 'Receta u orden') : '',
      w ? h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => uploadForm(id, pane, main, st) }, 'Adjuntar historia anterior') : '',
      h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => exportRecord(id, pane) }, 'Exportar / imprimir'));
    const sum = rec.summary || {};
    const consentOk = rec.consents.some((c) => c.kind === 'tratamiento_datos' && !c.revoked_at);
    if (w) {
      const more = h('button', { class: 'hc-mobile-only hc-extra', type: 'button', 'aria-expanded': 'false',
        onclick: () => more.setAttribute('aria-expanded', String(more.getAttribute('aria-expanded') !== 'true')) }, 'Más acciones');
      actions.firstElementChild.after(more);
    }
    const overview = h('div', { class: 'hc-panel hc-selected', id: 'hc-overview' },
      h('section', { class: 'i18-card' }, h('h4', { class: 'hc-sec' }, `Resumen clínico${rec.summary_at ? ' · ' + fmtTs(rec.summary_at) : ''}`),
        h('dl', { class: 'hc-dl' },
          h('dt', { class: 'hc-summary-allergy' }, 'Alergias'), h('dd', { class: 'hc-summary-allergy' }, sum.alergias || 'No registradas'),
          h('dt', {}, 'Antecedentes'), h('dd', {}, sum.antecedentes || '—'),
          h('dt', {}, 'Medicamentos actuales'), h('dd', {}, sum.medicamentos || '—'))),
      h('details', { class: 'hc-mobile-only hc-consent' }, h('summary', {}, 'Consentimientos'),
        rec.consents.length ? rec.consents.map(c => h('p', {}, CONSENT[c.kind] || c.kind, c.revoked_at ? ' · Revocado' : ' · Registrado')) : 'Sin registros.'));
    const notes = h('div', { class: 'hc-panel', id: 'hc-note-list' },
      h('h4', { class: 'hc-sec' }, `Notas (${rec.notes.length})`),
      h('div', { class: 'hc-notes' }, rec.notes.length ? rec.notes.map((n) => h('article', { class: 'hc-note' },
        h('header', {}, h('strong', {}, `${fmtDate(n.date)} · ${n.template_name}`),
          h('span', { class: `i18-badge ${n.status === 'firmada' ? 'i18-proximo' : 'i18-esta_semana'}` }, n.status === 'firmada' ? `Firmada${n.addenda ? ` · ${n.addenda} adenda(s)` : ''}` : 'Borrador'),
          h('button', { class: 'i18-link', type: 'button', onclick: () => viewNote(n.id, pane, main, st, id) }, 'Abrir')),
        h('div', { class: 'i18-sub' }, n.author || ''))) : note('Todavía no hay notas.')));
    const orders = h('div', { class: 'hc-panel', id: 'hc-orders' },
      h('h4', { class: 'hc-sec' }, 'Recetas y órdenes'), ordersList(id, pane, rpc));
    const files = h('div', { class: 'hc-panel', id: 'hc-files' },
      h('h4', { class: 'hc-sec' }, `Adjuntos (${rec.attachments.length})`),
      rec.attachments.length ? table([
        { label: 'Archivo', get: (a) => h('button', { class: 'i18-link', type: 'button', onclick: () => download(a.id, a.name, pane) }, a.name) },
        { label: 'Tipo', get: (a) => KIND[a.kind] || a.kind },
        { label: 'Descripción', get: (a) => a.description || '—' },
        { label: 'Fecha', get: (a) => fmtTs(a.at) }], rec.attachments) : note('Sin adjuntos. Puede adjuntar la historia que el paciente traiga de otro sistema (PDF o foto).'));
    const panels = [overview, notes, orders, files];
    const sections = h('nav', { class: 'hc-mobile-only hc-sections', 'aria-label': 'Secciones clínicas' });
    ['Resumen', `Notas (${rec.notes.length})`, 'Órdenes', 'Adjuntos'].forEach((label, index) => {
      sections.append(h('button', { type: 'button', 'aria-pressed': String(index === 0), 'aria-controls': panels[index].id,
        onclick: () => panels.forEach((panel, i) => {
          sections.children[i].setAttribute('aria-pressed', String(i === index));
          panel.classList.toggle('hc-selected', i === index);
        }) }, label));
    });
    main.classList.add('hc-record');
    main.replaceChildren(
      // 5.34.0 · pii() difumina nombre y cédula cuando el modo soporte está activo. La edad
      // y el sexo son datos clínicos relevantes para el soporte y no identifican al paciente.
      h('div', { class: 'hc-head' }, h('h3', {}, pii(p.name)),
        h('span', { class: 'i18-sub' },
          p.doc ? pii(p.doc) : null,
          p.doc && (age != null || p.sex) ? ' · ' : '',
          [age != null ? `${age} años` : null, p.sex].filter(Boolean).join(' · ')),
        h('div', { class: 'hc-mobile-only hc-allergy' }, h('strong', {}, 'Alergias'), sum.alergias || 'No registradas')),
      actions,
      consentOk ? '' : note(rec.mode === 'activa' ? 'Falta el consentimiento del paciente: regístrelo antes de escribir notas.' : 'Sin consentimiento registrado (en modo prueba no se exige).', rec.mode === 'activa' ? 'error' : 'info'),
      sections, overview, pane, notes, orders, files);
    return pane;   // 2.4 · la orden recién firmada se muestra en el panel nuevo
  }

  async function viewNote(noteId, pane, main, st, patientId) {
    const n = await guarded(pane, () => rpc('clinical_note', { p_id: noteId }));
    if (!n) return;
    const t = tplByCode[n.template] || { fields: [], name: n.template };
    const secs = ['S', 'O', 'A', 'P'].map((k) => {
      const fs = t.fields.filter((f) => (f.section || 'S') === k && n.content[f.key]);
      return fs.length ? [h('h5', { class: 'hc-sec' }, SECTION[k]), h('dl', { class: 'hc-dl' }, fs.flatMap((f) => [h('dt', {}, f.label), h('dd', {}, String(n.content[f.key]))]))] : [];
    }).flat();
    const add = h('div');
    const btns = h('div', { class: 'i18-actions' });
    if (st.can_write && n.status === 'borrador' && n.mine) {
      btns.append(h('button', { class: 'i18-btn', type: 'button', onclick: () => noteForm(patientId, n, pane, main, st) }, 'Editar borrador'),
        h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: async () => {
          if (!await confirmDialog('Borrar borrador', '¿Borrar este borrador? No se puede deshacer.', 'Borrar', true)) return;
          try { await rpc('delete_clinical_draft', { p_id: n.id }); openPatient(patientId, main, st); } catch (e) { pane.prepend(note(friendlyError(e), 'error')); }
        } }, 'Borrar borrador'));
    }
    if (st.can_write && n.status === 'firmada') {
      btns.append(h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: () => orderForm(pane, patientId, n.id, rpc, () => openPatient(patientId, main, st)) }, 'Receta u orden de esta consulta'));
      if (n.content.diagnosticos) {
        const dx = h('button', { class: 'i18-btn i18-sec', type: 'button' }, 'Pasar diagnóstico a la reclamación');
        dx.addEventListener('click', async () => {
          dx.disabled = true;
          try { const r = await rpc('note_diagnosis_to_claim', { p_note: n.id }); add.prepend(note(`Listo: la reclamación de la cita lleva ${r.codes}.`, 'ok')); }
          catch (e) { add.prepend(note(friendlyError(e), 'error')); } finally { dx.disabled = false; }
        });
        btns.append(dx);
      }
    }
    if (st.can_write && n.status === 'firmada') {
      const txt = h('textarea', { id: 'hc-add', rows: '3', maxlength: '4000', style: 'width:100%' });
      const go = h('button', { class: 'i18-btn', type: 'button' }, 'Firmar adenda');
      go.addEventListener('click', async () => {
        go.disabled = true;
        try { await rpc('add_clinical_addendum', { p_note: n.id, p_text: txt.value }); viewNote(n.id, pane, main, st, patientId); }
        catch (e) { add.prepend(note(friendlyError(e), 'error')); go.disabled = false; }
      });
      add.append(h('div', { class: 'hc-form' }, h('label', { for: 'hc-add' }, 'Agregar adenda (corrección o aclaración; la nota original no cambia)'), txt, h('div', {}, go)));
    }
    pane.replaceChildren(h('section', { class: 'hc-note' },
      h('header', {}, h('strong', {}, `${fmtDate(n.date)} · ${t.name}`), h('button', { class: 'i18-link', type: 'button', onclick: () => pane.replaceChildren() }, 'Cerrar')),
      ...secs,
      n.status === 'firmada' ? h('p', { class: 'i18-sub' }, `Firmada por ${n.signed_by} · ${fmtTs(n.signed_at)} · `,
        n.hash_ok ? '✔ Huella verificada: no ha cambiado desde la firma.' : '✖ La huella NO coincide: avise al Super Admin.', h('div', { class: 'hc-hash' }, n.hash)) : h('p', { class: 'i18-sub' }, 'Borrador sin firmar.'),
      n.addenda.length ? [h('h5', { class: 'hc-sec' }, 'Adendas'), ...n.addenda.map((a) => h('div', { class: 'i18-card' }, h('div', { class: 'i18-sub' }, `${fmtTs(a.at)} · ${a.by}`), h('p', { style: 'white-space:pre-wrap;margin:4px 0' }, a.text)))] : '',
      btns, add));
    pane.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  function noteForm(patientId, existing, pane, main, st) {
    const tpl = h('select', { id: 'hc-tpl' }, templates.filter((t) => t.code !== 'historia_importada').map((t) => h('option', { value: t.code, selected: existing?.template === t.code }, `${t.specialty} · ${t.name}`)));
    const date = h('input', { id: 'hc-date', type: 'date', value: existing?.date || new Date().toISOString().slice(0, 10) });
    const apt = h('select', { id: 'hc-apt' }, h('option', { value: '' }, 'Sin cita'));
    rpc('clinical_appointments', { p_patient: patientId }).then((l) => apt.append(...l.map((a) => h('option', { value: a.id, selected: existing?.appointment_id === a.id },
      `${fmtDate(a.date)} ${String(a.time || '').slice(0, 5)} · ${a.reason || a.status}${a.has_claim ? ' · con reclamación' : ''}`)))).catch(() => {});
    const fieldsBox = h('div');
    const inputs = {};
    const msg = h('div', { 'aria-live': 'polite' });
    function drawFields() {
      const t = tplByCode[tpl.value];
      const prev = Object.fromEntries(Object.entries(inputs).map(([k, el]) => [k, el.value]));
      Object.keys(inputs).forEach((k) => delete inputs[k]);
      fieldsBox.replaceChildren(...['S', 'O', 'A', 'P'].map((k) => {
        const fs = t.fields.filter((f) => (f.section || 'S') === k);
        if (!fs.length) return '';
        return h('fieldset', { class: 'i18-fs' }, h('legend', {}, SECTION[k]), h('div', { class: k === 'O' ? 'hc-grid' : '' }, fs.map((f) => {
          const id = `hc-f-${f.key}`;
          const val = prev[f.key] ?? existing?.content?.[f.key] ?? '';
          let el;
          if (f.type === 'heading') return h('h5', { class: 'hc-sec hc-wide hc-subhead' }, f.label);
          if (f.type === 'calc') {
            el = h('output', { id, class: 'hc-calc', 'aria-live': 'polite' }, '');
            el.value = '';
            inputs[f.key] = el;
            return h('label', { for: id, class: 'hc-calc-lbl' }, h('span', {}, f.label, h('small', { class: 'i18-sub' }, ' · automático')), el);
          }
          if (f.type === 'textarea') el = h('textarea', { id, rows: '3', maxlength: '8000' }, val);
          else if (f.type === 'select') el = h('select', { id }, h('option', { value: '' }, '—'), (f.options || []).map((o) => h('option', { value: o, selected: val === o }, o)));
          else el = h('input', { id, type: f.type === 'date' ? 'date' : 'text', inputmode: f.type === 'number' ? 'decimal' : null, value: val, placeholder: f.type === 'cie10' ? 'Ej.: I10, E11.9' : null });
          inputs[f.key] = el;
          return h('label', { for: id, class: f.type === 'textarea' ? 'hc-wide' : '' }, h('span', { class: f.required ? 'hc-req' : '' }, f.label), el);
        })));
      }));
      recalc();
    }
    // Cálculos automáticos: se rehacen con cada tecla. Las tablas de la OMS (≈ 480 KB) solo se descargan
    // si la plantilla tiene puntaje Z; mientras llegan, los Z muestran «Cargando tablas de la OMS…».
    let who = null; let whoLoading = false;
    function recalc() {
      const t = tplByCode[tpl.value];
      if (!t.fields.some((f) => f.type === 'calc')) return;
      if (needsWho(t.fields) && !who && !whoLoading) {
        whoLoading = true;
        loadWho().then((w) => { who = w; recalc(); })
          .catch(() => msg.replaceChildren(note('No se pudieron cargar las tablas de la OMS para el puntaje Z. Revise la conexión y vuelva a abrir la nota; el resto se calcula igual.', 'error')));
      }
      const vals = Object.fromEntries(Object.entries(inputs).map(([k, el]) => [k, el.value]));
      const out = computeAll(t.fields, vals, st.patient, date.value || null, who);
      for (const f of t.fields) {
        if (f.type !== 'calc' || !inputs[f.key]) continue;
        const v = out[f.key] ?? '';
        inputs[f.key].value = v || (who || !String(f.formula).startsWith('z_') ? v : (vals.peso || vals.talla ? 'Cargando tablas de la OMS…' : ''));
        inputs[f.key].textContent = inputs[f.key].value;
      }
    }
    fieldsBox.addEventListener('input', recalc);
    fieldsBox.addEventListener('change', recalc);
    date.addEventListener('change', recalc);
    tpl.addEventListener('change', drawFields);
    drawFields();
    // Plantilla sugerida según la especialidad del médico (solo en notas nuevas y si nadie la cambió).
    if (!existing) {
      let touched = false;
      tpl.addEventListener('change', () => { touched = true; }, { once: true });
      rpc('clinical_default_template', { p_patient: patientId }).then((code) => {
        if (touched || !tplByCode[code] || code === tpl.value) return;
        tpl.value = code; drawFields();
      }).catch(() => {});
    }
    const content = () => Object.fromEntries(Object.entries(inputs).map(([k, el]) => [k, String(el.value ?? '').trim()])
      .filter(([k, v]) => v !== '' && v !== 'Cargando tablas de la OMS…'));
    async function save() {
      return rpc('save_clinical_note', { p_id: existing?.id || null, p_patient: patientId, p_template: tpl.value, p_content: content(), p_encounter: date.value || null, p_appointment: apt.value || null });
    }
    const bSave = h('button', { class: 'i18-btn i18-sec', type: 'button' }, 'Guardar borrador');
    const bSign = h('button', { class: 'i18-btn', type: 'button' }, 'Guardar y firmar');
    bSave.addEventListener('click', async () => {
      bSave.disabled = true;
      try { const id = await save(); existing = { ...(existing || {}), id, template: tpl.value, content: content() }; msg.replaceChildren(note('Borrador guardado.', 'ok')); }
      catch (e) { msg.replaceChildren(note(friendlyError(e), 'error')); }
      finally { bSave.disabled = false; }
    });
    bSign.addEventListener('click', async () => {
      if (!await confirmDialog('Firmar nota', 'Al firmar, la nota queda bloqueada: solo podrá corregirse con adendas.', 'Firmar ahora', true)) return;
      bSign.disabled = true;
      try { const id = await save(); existing = { ...(existing || {}), id }; await rpc('sign_clinical_note', { p_id: id }); await openPatient(patientId, main, st); }
      catch (e) { msg.replaceChildren(note(friendlyError(e), 'error')); bSign.disabled = false; }
    });
    pane.replaceChildren(h('section', { class: 'hc-note hc-form' },
      h('header', {}, h('strong', {}, existing ? 'Editar borrador' : 'Nueva nota'), h('button', { class: 'i18-link', type: 'button', onclick: () => pane.replaceChildren() }, 'Cancelar')),
      h('div', { class: 'hc-grid' }, h('label', { for: 'hc-tpl' }, 'Plantilla', tpl), h('label', { for: 'hc-date' }, 'Fecha de la consulta', date), h('label', { for: 'hc-apt' }, 'Cita (para pasar el diagnóstico a la reclamación)', apt)),
      fieldsBox, h('p', { class: 'i18-sub' }, 'Los campos con * son obligatorios para firmar. El borrador puede guardarse incompleto.'),
      h('div', { class: 'i18-actions' }, bSave, bSign), msg));
    pane.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  function summaryForm(patientId, rec, pane, main, st) {
    const s = rec.summary || {};
    const mk = (k, label) => { const el = h('textarea', { id: `hc-s-${k}`, rows: '2', maxlength: '4000' }, s[k] || ''); return [h('label', { for: `hc-s-${k}` }, label, el), el]; };
    const [l1, a] = mk('alergias', 'Alergias'); const [l2, b] = mk('antecedentes', 'Antecedentes (personales, familiares, quirúrgicos)'); const [l3, c] = mk('medicamentos', 'Medicamentos actuales');
    const msg = h('div', { 'aria-live': 'polite' });
    const go = h('button', { class: 'i18-btn', type: 'button' }, 'Guardar resumen');
    go.addEventListener('click', async () => {
      go.disabled = true;
      try { await rpc('save_clinical_summary', { p_patient: patientId, p_content: { alergias: a.value.trim(), antecedentes: b.value.trim(), medicamentos: c.value.trim() } }); openPatient(patientId, main, st); }
      catch (e) { msg.replaceChildren(note(friendlyError(e), 'error')); go.disabled = false; }
    });
    pane.replaceChildren(h('section', { class: 'hc-note hc-form' }, h('header', {}, h('strong', {}, 'Resumen clínico'), h('button', { class: 'i18-link', type: 'button', onclick: () => pane.replaceChildren() }, 'Cancelar')),
      h('p', { class: 'i18-sub' }, 'Cada cambio guarda una versión nueva; las anteriores se conservan.'), l1, l2, l3, h('div', { class: 'i18-actions' }, go), msg));
  }

  function consentForm(patientId, pane, main, st) {
    const kind = h('select', { id: 'hc-ck' }, Object.entries(CONSENT).map(([k, v]) => h('option', { value: k }, v)));
    const method = h('select', { id: 'hc-cm' }, Object.entries(METHOD).map(([k, v]) => h('option', { value: k }, v)));
    const witness = h('input', { id: 'hc-cw', placeholder: 'Solo si es verbal' });
    const msg = h('div', { 'aria-live': 'polite' });
    const go = h('button', { class: 'i18-btn', type: 'button' }, 'Registrar consentimiento');
    go.addEventListener('click', async () => {
      go.disabled = true;
      try { await rpc('record_clinical_consent', { p_patient: patientId, p_kind: kind.value, p_method: method.value, p_witness: witness.value || null }); openPatient(patientId, main, st); }
      catch (e) { msg.replaceChildren(note(friendlyError(e), 'error')); go.disabled = false; }
    });
    pane.replaceChildren(h('section', { class: 'hc-note hc-form' }, h('header', {}, h('strong', {}, 'Consentimiento del paciente'), h('button', { class: 'i18-link', type: 'button', onclick: () => pane.replaceChildren() }, 'Cancelar')),
      h('p', { class: 'i18-sub' }, 'Registre que el paciente autorizó el uso de sus datos de salud. Guarde el papel firmado en el consultorio o adjúntelo como «Otro».'),
      h('label', { for: 'hc-ck' }, 'Tipo', kind), h('label', { for: 'hc-cm' }, 'Cómo lo dio', method), h('label', { for: 'hc-cw' }, 'Testigo', witness),
      h('div', { class: 'i18-actions' }, go), msg));
  }

  function uploadForm(patientId, pane, main, st) {
    const org = orgSel.value;
    const file = h('input', { id: 'hc-file', type: 'file', accept: 'application/pdf,image/jpeg,image/png,image/webp' });
    const kind = h('select', { id: 'hc-fk' }, Object.entries(KIND).map(([k, v]) => h('option', { value: k }, v)));
    const desc = h('input', { id: 'hc-fd', maxlength: '300', placeholder: 'Ej.: Historia del Dr. X, 2019-2025' });
    const msg = h('div', { 'aria-live': 'polite' });
    const go = h('button', { class: 'i18-btn', type: 'button' }, 'Subir');
    go.addEventListener('click', async () => {
      const f = file.files[0];
      if (!f) { msg.replaceChildren(note('Elija un archivo PDF, JPG o PNG.', 'error')); return; }
      if (f.size > 10 * 1024 * 1024) { msg.replaceChildren(note('El archivo pasa de 10 MB. Divídalo o redúzcalo e intente de nuevo.', 'error')); return; }
      if (!['application/pdf', 'image/jpeg', 'image/png', 'image/webp'].includes(f.type)) { msg.replaceChildren(note('Solo se aceptan PDF, JPG, PNG o WEBP.', 'error')); return; }
      go.disabled = true; msg.replaceChildren(note('Subiendo…'));
      const ext = f.type === 'application/pdf' ? 'pdf' : f.type === 'image/png' ? 'png' : f.type === 'image/webp' ? 'webp' : 'jpg';
      const path = `${org}/${patientId}/${crypto.randomUUID()}.${ext}`;
      try {
        const { error } = await supabase.storage.from('clinical-records').upload(path, f, { contentType: f.type, upsert: false });
        if (error) throw new Error('No se pudo subir el archivo. Revise su conexión e intente de nuevo.');
        await rpc('register_clinical_attachment', { p_patient: patientId, p_path: path, p_file_name: f.name, p_kind: kind.value, p_description: desc.value || null });
        openPatient(patientId, main, st);
      } catch (e) { msg.replaceChildren(note(friendlyError(e), 'error')); go.disabled = false; }
    });
    pane.replaceChildren(h('section', { class: 'hc-note hc-form' }, h('header', {}, h('strong', {}, 'Adjuntar documento'), h('button', { class: 'i18-link', type: 'button', onclick: () => pane.replaceChildren() }, 'Cancelar')),
      h('p', { class: 'i18-sub' }, 'Para pacientes que traen su historia de otro sistema: súbala en PDF o foto. Los adjuntos no se pueden borrar ni reemplazar.'),
      h('label', { for: 'hc-file' }, 'Archivo (PDF, JPG, PNG o WEBP, máximo 10 MB)', file), h('label', { for: 'hc-fk' }, 'Tipo', kind), h('label', { for: 'hc-fd' }, 'Descripción', desc),
      h('div', { class: 'i18-actions' }, go), msg));
  }

  async function download(id, name, pane) {
    try {
      const path = await rpc('log_clinical_download', { p_attachment: id });
      const { data, error } = await supabase.storage.from('clinical-records').createSignedUrl(path, 60);
      if (error) throw new Error('No se pudo abrir el archivo. Intente de nuevo.');
      window.open(data.signedUrl, '_blank', 'noopener');
    } catch (e) { pane.prepend(note(e.message || `No se pudo abrir ${name}.`, 'error')); }
  }

  async function exportRecord(patientId, pane) {
    const x = await guarded(pane, () => rpc('clinical_export', { p_patient: patientId }));
    if (!x) return;
    const notes = x.notes.map((n) => h('article', { class: 'hc-note' },
      h('header', {}, h('strong', {}, `${fmtDate(n.date)} · ${n.template}`)),
      h('dl', { class: 'hc-dl' }, (n.fields || []).filter((f) => n.content[f.key]).flatMap((f) => [h('dt', {}, f.label), h('dd', {}, String(n.content[f.key]))])),
      h('p', { class: 'i18-sub' }, `Firmada por ${n.signed_by} el ${fmtTs(n.signed_at)}`, h('div', { class: 'hc-hash' }, n.hash)),
      n.addenda.map((a) => h('div', { class: 'i18-card' }, h('div', { class: 'i18-sub' }, `Adenda · ${fmtTs(a.at)} · ${a.by}`), h('p', { style: 'white-space:pre-wrap;margin:4px 0' }, a.text)))));
    const s = x.summary || {};
    pane.replaceChildren(h('section', {},
      h('div', { class: 'i18-actions hc-actions' }, h('button', { class: 'i18-btn', type: 'button', onclick: () => window.print() }, 'Imprimir o guardar en PDF'),
        h('button', { class: 'i18-link', type: 'button', onclick: () => pane.replaceChildren() }, 'Cerrar')),
      h('h3', {}, `Historia clínica · ${x.patient.name}`),
      h('p', { class: 'i18-sub' }, `${x.organization} · Documento ${x.patient.doc || '—'} · Generada el ${fmtTs(x.generated_at)} por ${x.generated_by}. CONFIDENCIAL: datos de salud.`),
      h('dl', { class: 'hc-dl' }, h('dt', {}, 'Alergias'), h('dd', {}, s.alergias || '—'), h('dt', {}, 'Antecedentes'), h('dd', {}, s.antecedentes || '—'), h('dt', {}, 'Medicamentos'), h('dd', {}, s.medicamentos || '—')),
      ...notes,
      x.attachments.length ? h('p', { class: 'i18-sub' }, `Adjuntos en SOFA: ${x.attachments.map((a) => a.name).join(', ')}`) : ''));
    pane.scrollIntoView({ behavior: 'smooth', block: 'start' });
  }

  async function accessLog(org, main) {
    const rows = await guarded(main, () => rpc('clinical_access_report', { p_org: org }));
    if (!rows) return;
    const ACT = { ver: 'Vio', crear: 'Creó nota', editar: 'Editó borrador', firmar: 'Firmó', adenda: 'Adenda', exportar: 'Exportó', adjuntar: 'Adjuntó', descargar: 'Abrió adjunto',
      consentimiento: 'Consentimiento', resumen: 'Resumen', borrar_borrador: 'Borró borrador', acceso_emergencia: '⚠ Acceso de emergencia', modo: 'Cambio de modo' };
    main.replaceChildren(h('h3', {}, 'Bitácora de accesos (últimos 30 días)'),
      note('Cada vez que alguien ve, escribe o exporta una historia queda registrado aquí. La bitácora no se puede borrar ni modificar.'),
      table([{ label: 'Fecha', get: (r) => fmtTs(r.at) }, { label: 'Usuario', get: (r) => r.user }, { label: 'Acción', get: (r) => ACT[r.action] || r.action },
        { label: 'Paciente', get: (r) => r.patient || '—' }, { label: 'Detalle', get: (r) => (r.action === 'firmar' ? '' : r.detail) || '' }], rows));
  }
}
