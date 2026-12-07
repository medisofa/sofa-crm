/** SOFA · 5.56.0 · HCE · Firma médico-legal del encuentro.
 *
 *  Pantalla focalizada para el médico: toma una cita (appointment_id) desde el
 *  hash ("#/firmar-encuentro/<id>"), carga el feed de encuentros del paciente
 *  desde v_encounter_feed, muestra el formulario SOAP y firma el encuentro
 *  llamando a sign_encounter(). La firma es inmutable (trigger de BD) y el
 *  SHA se calcula server-side.
 *
 *  Compatibilidad: módulo nuevo, no toca historia-clinica.js ni sus flujos.
 *  Solo el médico asignado (provider_id = auth.uid()) puede firmar (RPC
 *  server-side lo valida; la UI también esconde el botón si no aplica).
 *
 *  Siguiente iteración: encadenar con capture_claim al firmar para encolar
 *  la reclamación. Este PR entrega solo el flujo de firma.
 */
import { sb } from '../supabase.js';
import { encounterFeedByPatient, signEncounterAndQueue, appendToSignedEncounter, encounterFamily, getAppointment, cie10Suggest } from '../services/consultorio.js';
import { toast, friendlyError } from '../utils/ui.js';

/** 5.64 · Traducción de errores médico-legales a mensajes al usuario.
 *  P0IDM: operación duplicada (misma idempotency_key ya aplicada en la org).
 *  P0IMM: intento de mutar un encuentro firmado (trigger de inmutabilidad). */
function signError(e) {
  const code = e?.code || e?.details?.code || '';
  if (code === 'P0IDM') return 'Esta firma ya fue registrada. Si no viste el resultado, recarga la cita.';
  if (code === 'P0IMM') return 'El encuentro ya está firmado y es inmutable. Usa un addendum para corregir.';
  return friendlyError(e);
}

const fmtDate = (iso) => iso ? new Date(iso + (iso.length === 10 ? 'T00:00:00' : '')).toLocaleDateString('es-DO', { day: '2-digit', month: 'short', year: 'numeric' }) : '—';
const fmtTime = (hms) => hms ? hms.slice(0, 5) : '';
const fmtTs = (iso) => iso ? new Date(iso).toLocaleString('es-DO', { dateStyle: 'short', timeStyle: 'short' }) : '—';
const shortSha = (sha) => sha ? `${sha.slice(0, 7)}…${sha.slice(-4)}` : '—';

/** CSS encapsulado. Se inyecta una sola vez. */
function ensureStyles() {
  if (document.getElementById('hce-firma-css')) return;
  const style = document.createElement('style');
  style.id = 'hce-firma-css';
  style.textContent = `
    .hfw{display:flex;flex-direction:column;gap:14px;max-width:960px;margin:0 auto}
    .hfw h2{margin:0}
    .hfw .hf-sub{color:var(--muted,#5b6674);font-size:13px;margin-top:4px}
    .hf-card{background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:12px;padding:16px 18px;box-shadow:0 2px 10px rgba(0,0,0,.04)}
    .hf-pat{display:flex;align-items:center;gap:14px;flex-wrap:wrap}
    .hf-pat .av{width:44px;height:44px;border-radius:50%;background:linear-gradient(135deg,var(--primary,#1f6feb),#7c3aed);color:#fff;display:grid;place-items:center;font-weight:700;font-size:16px}
    .hf-pat .pname{font-weight:600;font-size:15px}
    .hf-pat .pmeta{color:var(--muted,#5b6674);font-size:12px;margin-top:2px}
    .hf-pill{display:inline-flex;align-items:center;gap:6px;padding:3px 10px;border-radius:999px;font-size:11px;font-weight:500}
    .hf-pill.ok{background:#dff5e6;color:#0f9d58}
    .hf-pill.warn{background:#fff4e0;color:#d97706}
    .hf-pill.brand{background:#e6f0ff;color:#1f6feb}
    .hf-dot{width:6px;height:6px;border-radius:50%;background:currentColor;display:inline-block;opacity:.8}
    .hf-soap{display:grid;grid-template-columns:100px 1fr;gap:12px 14px;align-items:start}
    @media (max-width: 640px){.hf-soap{grid-template-columns:1fr;gap:4px 0}.hf-soap label{padding-top:8px}}
    .hf-soap label{font-weight:600;color:var(--muted,#5b6674);font-size:11px;text-transform:uppercase;letter-spacing:.04em;padding-top:10px}
    .hf-soap textarea{width:100%;min-height:76px;border:1px solid var(--border,#e4e6e0);border-radius:8px;padding:10px 12px;font:inherit;font-size:13px;resize:vertical;background:var(--bg,#fff);color:inherit;box-sizing:border-box}
    .hf-soap textarea:focus{outline:2px solid var(--primary,#1f6feb);outline-offset:-1px}
    .hf-soap input[type=text]{width:100%;border:1px solid var(--border,#e4e6e0);border-radius:8px;padding:8px 10px;font:inherit;font-size:13px;box-sizing:border-box}
    .hf-actions{display:flex;justify-content:flex-end;gap:10px;margin-top:14px;flex-wrap:wrap}
    .hf-btn{all:unset;cursor:pointer;padding:9px 18px;border-radius:8px;font-weight:500;font-size:13px;background:var(--primary,#1f6feb);color:#fff;transition:background 120ms}
    .hf-btn:hover{background:#1557c0}
    .hf-btn:disabled{background:#8ab0e8;cursor:not-allowed}
    .hf-btn.sec{background:transparent;color:var(--primary,#1f6feb);border:1px solid var(--border,#e4e6e0)}
    .hf-btn.sec:hover{background:#e6f0ff}
    .hf-signed-bar{display:flex;align-items:center;gap:10px;padding:10px 14px;background:#dff5e6;color:#0f9d58;border-radius:8px;font-size:13px;font-weight:500;flex-wrap:wrap}
    .hf-signed-bar code{background:rgba(0,0,0,.06);padding:1px 6px;border-radius:4px;font-size:11px;color:inherit}
    .hf-feed{display:flex;flex-direction:column;gap:8px}
    .hf-feed-item{padding:10px 12px;border:1px solid var(--border,#e4e6e0);border-left:3px solid #d1d5db;border-radius:8px;font-size:12px}
    .hf-feed-item.signed{border-left-color:#0f9d58}
    .hf-feed-item .ft{display:flex;justify-content:space-between;gap:10px;flex-wrap:wrap}
    .hf-feed-item .fm{color:var(--muted,#5b6674);margin-top:4px}
    .hf-err{background:#fdecea;color:#c0392b;padding:10px 14px;border-radius:8px;font-size:13px}
    .hf-muted{color:var(--muted,#5b6674);font-size:12px}
    /* 5.64 · Picker CIE-10 */
    .cie10-pick{position:relative}
    .cie10-chips{display:flex;flex-wrap:wrap;gap:6px;align-items:center;min-height:38px;border:1px solid var(--border,#e4e6e0);border-radius:8px;padding:6px 8px;background:var(--bg,#fff);box-sizing:border-box}
    .cie10-chips:focus-within{outline:2px solid var(--primary,#1f6feb);outline-offset:-1px}
    .cie10-chip{display:inline-flex;align-items:center;gap:6px;background:#e6f0ff;color:#1557c0;padding:2px 4px 2px 8px;border-radius:999px;font-size:12px;font-weight:600}
    .cie10-chip .x{cursor:pointer;background:rgba(21,87,192,.15);border-radius:50%;width:16px;height:16px;display:grid;place-items:center;font-size:10px;line-height:1}
    .cie10-chip .x:hover{background:rgba(21,87,192,.3)}
    .cie10-chip .ttl{color:#1557c0;opacity:.75;font-weight:400;font-size:11px}
    .cie10-input{flex:1;min-width:90px;border:none;outline:none;background:transparent;font:inherit;font-size:13px;color:inherit;padding:2px 2px}
    .cie10-dropdown{position:absolute;left:0;right:0;top:calc(100% + 2px);background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:8px;box-shadow:0 6px 24px rgba(0,0,0,.08);z-index:20;max-height:260px;overflow:auto}
    .cie10-opt{padding:8px 10px;cursor:pointer;display:flex;gap:8px;align-items:baseline;border-bottom:1px solid rgba(0,0,0,.04)}
    .cie10-opt:last-child{border-bottom:none}
    .cie10-opt:hover,.cie10-opt.active{background:#f0f4fb}
    .cie10-opt code{font-weight:700;color:#1557c0;font-size:12px;background:none;padding:0}
    .cie10-opt .t{flex:1;font-size:12px;color:var(--fg,#111)}
    .cie10-opt .r{font-size:10px;color:var(--muted,#5b6674);text-transform:uppercase;letter-spacing:.04em}
    .cie10-empty{padding:10px 12px;font-size:12px;color:var(--muted,#5b6674)}
  `;
  document.head.appendChild(style);
}

/** Parsea el appointment_id del hash. Acepta "#/firmar-encuentro/<uuid>". */
function appointmentFromHash() {
  const h = String(location.hash || '').replace(/^#\/?/, '');
  const parts = h.split('/');
  return parts[1] || null;
}

/** Render principal. @param {HTMLElement} root @param {{role?:string}} [ctx] */
export async function render(root, ctx = {}) {
  ensureStyles();
  root.replaceChildren();
  const w = document.createElement('div');
  w.className = 'hfw';
  w.innerHTML = '<h2>Firmar encuentro</h2><div class="hf-sub">Cadena de custodia médico-legal. Una vez firmado, el SOAP queda inmutable.</div>';
  root.appendChild(w);

  const apptId = appointmentFromHash();
  if (!apptId) {
    w.appendChild(renderErr('Ruta incompleta. Acceda desde la cita en la agenda (p. ej. #/firmar-encuentro/<id>).'));
    return;
  }

  let appt;
  try { appt = await getAppointment(apptId); }
  catch (e) { w.appendChild(renderErr(friendlyError(e))); return; }
  if (!appt) { w.appendChild(renderErr('Cita no encontrada o sin acceso.')); return; }

  const { data: me } = await sb().auth.getUser();
  const myUid = me?.user?.id || null;
  const isMine = myUid && appt.provider_id === myUid;

  w.appendChild(renderPatient(appt));

  if (appt.signed_at) {
    w.appendChild(renderSignedBanner(appt));
    w.appendChild(renderReadOnlySoap(appt.clinical_json || {}));
    if (isMine) {
      w.appendChild(renderAddendumBlock(appt, async (soap, reason, idemKey) => {
        try {
          const res = await appendToSignedEncounter(appt.id, soap, reason, idemKey);
          toast('Addendum firmado · SHA ' + shortSha(res.signature_sha));
          render(root, ctx);
        } catch (e) { toast(signError(e), 'error'); }
      }));
      try {
        const fam = await encounterFamily(appt.id);
        if (fam && fam.length > 1) w.appendChild(renderFamily(fam, appt.id));
      } catch (e) { console.warn('No se pudo cargar v_encounter_family:', e); }
    }
  } else if (!isMine) {
    w.appendChild(renderErr('Solo el médico asignado a este encuentro puede firmarlo.'));
    w.appendChild(renderReadOnlySoap(appt.clinical_json || {}));
  } else {
    w.appendChild(renderSoapForm(appt, async (soap, idemKey) => {
      try {
        const res = await signEncounterAndQueue(apptId, soap, idemKey);
        // Mensajes separados: firma, reclamación, revisión CIE-10, SIMON. Cada uno es independiente.
        toast('Encuentro firmado · SHA ' + shortSha(res.signature_sha));
        if (res.queued) {
          toast(`Reclamación encolada · ${res.procedures_queued} procedimiento(s)`, 'ok');
        } else if (res.reason === 'no_procedures') {
          toast('Sin procedimientos: no se encoló reclamación.', 'info');
        } else if (res.reason === 'already_queued') {
          toast('La reclamación ya estaba encolada previamente.', 'info');
        }
        // 5.65 · Etapa 3 Fase B · banderas de Fase B
        if (res.dx_review_count > 0) {
          toast(`Aviso: ${res.dx_review_count} línea(s) marcada(s) para revisión de diagnóstico CIE-10.`, 'info');
        }
        if (res.simon_requests_created > 0) {
          toast(`Generada(s) ${res.simon_requests_created} solicitud(es) SIMON. Revísalas en #/simon.`, 'ok');
        }
        render(root, ctx);
      } catch (e) {
        toast(signError(e), 'error');
      }
    }));
  }

  // Feed del paciente (encuentros previos). Solo si tenemos patient_id.
  if (appt.patient_id) {
    try {
      const feed = await encounterFeedByPatient(appt.patient_id);
      w.appendChild(renderFeed(feed, apptId));
    } catch (e) {
      // No-crítico: el feed es contexto, no bloquea la firma.
      console.warn('No se pudo cargar v_encounter_feed:', e);
    }
  }
}

function renderErr(msg) {
  const d = document.createElement('div');
  d.className = 'hf-err';
  d.textContent = msg;
  return d;
}

function renderPatient(a) {
  const card = document.createElement('div');
  card.className = 'hf-card';
  const name = String(a.patient_name || 'Paciente').trim();
  const initials = name.split(/\s+/).filter(Boolean).slice(0, 2).map(s => s[0]).join('').toUpperCase() || '·';
  const payer = a.payer_type === 'ars' && a.ars?.name ? a.ars.name : (a.payer_type === 'privado' ? 'Privado' : 'ARS');
  const member = a.member_number ? ` · afiliado ${a.member_number}` : '';
  const auth = a.authorization_number ? ` · autorización ${a.authorization_number}` : '';
  card.innerHTML = `
    <div class="hf-pat">
      <div class="av"></div>
      <div style="flex:1; min-width:0;">
        <div class="pname"></div>
        <div class="pmeta"></div>
      </div>
      <div class="hf-status"></div>
    </div>`;
  card.querySelector('.av').textContent = initials;
  card.querySelector('.pname').textContent = name;
  card.querySelector('.pmeta').textContent = `${payer}${member} · ${fmtDate(a.appointment_date)} ${fmtTime(a.appointment_time)}${auth}`;
  const status = card.querySelector('.hf-status');
  if (a.signed_at) {
    const p = document.createElement('span'); p.className = 'hf-pill ok';
    p.innerHTML = '<span class="hf-dot"></span> Firmado';
    status.appendChild(p);
  } else {
    const p = document.createElement('span'); p.className = 'hf-pill warn';
    p.innerHTML = '<span class="hf-dot"></span> Pendiente de firma';
    status.appendChild(p);
  }
  return card;
}

function renderSignedBanner(a) {
  const d = document.createElement('div');
  d.className = 'hf-signed-bar';
  d.innerHTML = `<span>✓</span><span style="flex:1;">Firmado ${fmtTs(a.signed_at)} · SHA <code></code></span>`;
  d.querySelector('code').textContent = shortSha(a.signature_sha);
  return d;
}

function renderReadOnlySoap(soap) {
  const card = document.createElement('div');
  card.className = 'hf-card';
  card.innerHTML = '<div class="hf-soap"></div>';
  const g = card.querySelector('.hf-soap');
  const sections = [
    ['Subjetivo', soap.subjective],
    ['Objetivo', soap.objective],
    ['Análisis', soap.assessment],
    ['Plan', soap.plan]
  ];
  for (const [label, text] of sections) {
    const l = document.createElement('label'); l.textContent = label;
    const p = document.createElement('div'); p.textContent = text || '—';
    p.style.whiteSpace = 'pre-wrap';
    p.style.fontSize = '13px';
    p.style.paddingTop = '10px';
    g.append(l, p);
  }
  if (Array.isArray(soap.diagnoses) && soap.diagnoses.length) {
    const l = document.createElement('label'); l.textContent = 'Diagnósticos';
    const p = document.createElement('div');
    p.style.paddingTop = '10px';
    for (const code of soap.diagnoses) {
      const t = document.createElement('code');
      t.textContent = code;
      t.style.cssText = 'background:#f0f2f8;padding:2px 8px;border-radius:4px;font-size:11px;margin-right:6px;';
      p.appendChild(t);
    }
    g.append(l, p);
  }
  return card;
}

/** 5.64 · Picker CIE-10 contra cie10_catalog.
 *  Chips + input con dropdown. Debounce 220ms. Esc cierra, ↑/↓/Enter navegan.
 *  @param {HTMLElement} host contenedor vacío donde se monta el picker
 *  @param {{initial?:string[], procedureId?:string, placeholder?:string}} opts
 *  @returns {{getCodes:()=>string[]}} */
function mountCie10Picker(host, opts = {}) {
  const codes = new Map(); // code -> title_es
  for (const c of (opts.initial || [])) if (c) codes.set(String(c).toUpperCase(), '');
  host.classList.add('cie10-pick');
  host.innerHTML = `
    <div class="cie10-chips" tabindex="-1">
      <input class="cie10-input" type="text" autocomplete="off" spellcheck="false" placeholder="${opts.placeholder || 'Busca código o descripción (ej: I10, hipertensión)'}">
    </div>
    <div class="cie10-dropdown" hidden></div>`;
  const chipsWrap = host.querySelector('.cie10-chips');
  const input = host.querySelector('.cie10-input');
  const dd = host.querySelector('.cie10-dropdown');
  let activeIdx = -1;
  let currentOpts = [];
  let timer = null;
  let token = 0;

  const renderChips = () => {
    chipsWrap.querySelectorAll('.cie10-chip').forEach(n => n.remove());
    const frag = document.createDocumentFragment();
    for (const [code, title] of codes) {
      const chip = document.createElement('span');
      chip.className = 'cie10-chip';
      chip.innerHTML = `<span><b></b>${title ? ' · <span class="ttl"></span>' : ''}</span><span class="x" aria-label="Quitar">×</span>`;
      chip.querySelector('b').textContent = code;
      if (title && chip.querySelector('.ttl')) chip.querySelector('.ttl').textContent = title;
      chip.querySelector('.x').addEventListener('click', (ev) => { ev.stopPropagation(); codes.delete(code); renderChips(); });
      frag.appendChild(chip);
    }
    chipsWrap.insertBefore(frag, input);
  };

  const close = () => { dd.hidden = true; activeIdx = -1; currentOpts = []; };
  const add = (code, title) => {
    const C = String(code || '').toUpperCase().trim();
    if (!C) return;
    codes.set(C, title || codes.get(C) || '');
    input.value = '';
    renderChips();
    close();
    input.focus();
  };
  const renderDropdown = () => {
    dd.replaceChildren();
    if (!currentOpts.length) {
      const empty = document.createElement('div');
      empty.className = 'cie10-empty';
      empty.textContent = 'Sin resultados.';
      dd.appendChild(empty);
      dd.hidden = false;
      return;
    }
    currentOpts.forEach((opt, i) => {
      const row = document.createElement('div');
      row.className = 'cie10-opt' + (i === activeIdx ? ' active' : '');
      row.innerHTML = '<code></code><span class="t"></span><span class="r"></span>';
      row.querySelector('code').textContent = opt.code;
      row.querySelector('.t').textContent = opt.title_es || opt.title_en || '';
      row.querySelector('.r').textContent = opt.matched_by || opt.confidence || '';
      row.addEventListener('mousedown', (ev) => { ev.preventDefault(); add(opt.code, opt.title_es || opt.title_en || ''); });
      dd.appendChild(row);
    });
    dd.hidden = false;
  };
  const search = async (q) => {
    const my = ++token;
    try {
      const rows = await cie10Suggest({ query: q || null, procedureId: !q ? (opts.procedureId || null) : null, limit: 10 });
      if (my !== token) return;
      currentOpts = Array.isArray(rows) ? rows : [];
      activeIdx = currentOpts.length ? 0 : -1;
      renderDropdown();
    } catch (e) {
      if (my !== token) return;
      currentOpts = [];
      renderDropdown();
    }
  };

  input.addEventListener('input', () => {
    const v = input.value.trim();
    clearTimeout(timer);
    if (v.length < 2) { close(); return; }
    timer = setTimeout(() => search(v), 220);
  });
  input.addEventListener('focus', () => {
    if (opts.procedureId && !input.value.trim()) search('');
  });
  input.addEventListener('keydown', (ev) => {
    if (ev.key === 'Escape') { close(); return; }
    if (ev.key === 'Backspace' && !input.value && codes.size) {
      const last = [...codes.keys()].pop(); codes.delete(last); renderChips(); return;
    }
    if (dd.hidden) return;
    if (ev.key === 'ArrowDown') { ev.preventDefault(); activeIdx = Math.min(activeIdx + 1, currentOpts.length - 1); renderDropdown(); }
    else if (ev.key === 'ArrowUp') { ev.preventDefault(); activeIdx = Math.max(activeIdx - 1, 0); renderDropdown(); }
    else if (ev.key === 'Enter') {
      ev.preventDefault();
      const opt = currentOpts[activeIdx];
      if (opt) add(opt.code, opt.title_es || opt.title_en || '');
    }
  });
  chipsWrap.addEventListener('click', (ev) => { if (ev.target === chipsWrap) input.focus(); });
  document.addEventListener('mousedown', (ev) => { if (!host.contains(ev.target)) close(); }, { capture: true });

  renderChips();
  return { getCodes: () => [...codes.keys()] };
}

function renderSoapForm(a, onSign) {
  const card = document.createElement('div');
  card.className = 'hf-card';
  const seed = a.clinical_json || {};
  card.innerHTML = `
    <div class="hf-soap">
      <label for="hf-s">Subjetivo</label>
      <textarea id="hf-s" placeholder="Motivo de consulta, síntomas referidos, antecedentes relevantes…"></textarea>
      <label for="hf-o">Objetivo</label>
      <textarea id="hf-o" placeholder="Signos vitales, examen físico, hallazgos de imagen o laboratorio…"></textarea>
      <label for="hf-a">Análisis</label>
      <textarea id="hf-a" placeholder="Impresión diagnóstica, interpretación clínica…"></textarea>
      <label for="hf-p">Plan</label>
      <textarea id="hf-p" placeholder="Tratamiento, órdenes, seguimiento…"></textarea>
      <label>Diagnósticos CIE-10</label>
      <div id="hf-dx-pick"></div>
    </div>
    <div class="hf-actions">
      <button class="hf-btn sec" type="button" data-act="cancel">Cancelar</button>
      <button class="hf-btn" type="button" data-act="sign">Firmar encuentro</button>
    </div>
    <div class="hf-muted" style="margin-top:8px;">Al firmar: el SOAP queda inmutable y se asocia un SHA calculado en el servidor. Las correcciones médico-legales se registran como addendum.</div>
  `;
  const $ = (sel) => card.querySelector(sel);
  $('#hf-s').value = seed.subjective || '';
  $('#hf-o').value = seed.objective || '';
  $('#hf-a').value = seed.assessment || '';
  $('#hf-p').value = seed.plan || '';
  const picker = mountCie10Picker($('#hf-dx-pick'), {
    initial: Array.isArray(seed.diagnoses) ? seed.diagnoses : [],
    procedureId: a.service_line_id || null
  });

  // 5.64 · Etapa 3 · Idempotency key por diálogo. Se reutiliza entre reintentos de
  // red para que el servidor desduplique vía (operation, key, org) con SQLSTATE P0IDM.
  const idemKey = (globalThis.crypto?.randomUUID?.() || `hf-${Date.now()}-${Math.random().toString(16).slice(2)}`);

  $('[data-act=cancel]').addEventListener('click', () => history.back());
  $('[data-act=sign]').addEventListener('click', async (ev) => {
    const btn = ev.currentTarget;
    const subjective = $('#hf-s').value.trim();
    const objective = $('#hf-o').value.trim();
    const assessment = $('#hf-a').value.trim();
    const plan = $('#hf-p').value.trim();
    if (!subjective && !objective && !assessment && !plan) {
      toast('El SOAP no puede estar vacío por completo.', 'error');
      return;
    }
    const diagnoses = picker.getCodes();
    const soap = { subjective, objective, assessment, plan, diagnoses, signed_via: 'hce-firma/5.64' };
    btn.disabled = true;
    btn.textContent = 'Firmando…';
    try { await onSign(soap, idemKey); }
    finally { btn.disabled = false; btn.textContent = 'Firmar encuentro'; }
  });
  return card;
}

function renderAddendumBlock(a, onSubmit) {
  const card = document.createElement('div');
  card.className = 'hf-card';
  card.innerHTML = `
    <h3 style="margin:0 0 10px;font-size:14px;">Agregar addendum</h3>
    <div class="hf-muted" style="margin-bottom:10px;">
      El encuentro firmado no se modifica. Un addendum es una nota nueva, también firmada e inmutable, ligada al encuentro original.
    </div>
    <details class="hf-addendum">
      <summary class="hf-btn sec" style="width:fit-content;">Crear addendum</summary>
      <div style="margin-top:14px;" class="hf-soap">
        <label for="ha-reason">Motivo</label>
        <input id="ha-reason" type="text" required minlength="10" placeholder="Ej: ampliación del plan terapéutico tras resultado de laboratorio">
        <label for="ha-s">Subjetivo</label><textarea id="ha-s"></textarea>
        <label for="ha-o">Objetivo</label><textarea id="ha-o"></textarea>
        <label for="ha-a">Análisis</label><textarea id="ha-a"></textarea>
        <label for="ha-p">Plan</label><textarea id="ha-p"></textarea>
        <label>Diagnósticos CIE-10</label>
        <div id="ha-dx-pick"></div>
      </div>
      <div class="hf-actions" style="margin-top:14px;">
        <button class="hf-btn" type="button" data-act="sign-addendum">Firmar addendum</button>
      </div>
    </details>
  `;
  const $ = (sel) => card.querySelector(sel);
  const picker = mountCie10Picker($('#ha-dx-pick'), { procedureId: a.service_line_id || null });
  // 5.64 · idempotency key del addendum, distinto del de la firma original
  const idemKey = (globalThis.crypto?.randomUUID?.() || `ha-${Date.now()}-${Math.random().toString(16).slice(2)}`);
  $('[data-act=sign-addendum]').addEventListener('click', async (ev) => {
    const btn = ev.currentTarget;
    const reason = $('#ha-reason').value.trim();
    if (reason.length < 10) { toast('El motivo del addendum requiere al menos 10 caracteres.', 'error'); return; }
    const subjective = $('#ha-s').value.trim();
    const objective = $('#ha-o').value.trim();
    const assessment = $('#ha-a').value.trim();
    const plan = $('#ha-p').value.trim();
    if (!subjective && !objective && !assessment && !plan) {
      toast('El addendum no puede estar vacío por completo.', 'error'); return;
    }
    const diagnoses = picker.getCodes();
    const soap = { subjective, objective, assessment, plan, diagnoses, signed_via: 'hce-firma/5.64/addendum' };
    btn.disabled = true; btn.textContent = 'Firmando addendum…';
    try { await onSubmit(soap, reason, idemKey); }
    finally { btn.disabled = false; btn.textContent = 'Firmar addendum'; }
  });
  return card;
}

function renderFamily(fam, currentId) {
  const card = document.createElement('div');
  card.className = 'hf-card';
  card.innerHTML = '<h3 style="margin:0 0 10px;font-size:14px;">Historial del encuentro</h3>';
  const list = document.createElement('div');
  list.className = 'hf-feed';
  for (const r of fam) {
    const item = document.createElement('div');
    item.className = 'hf-feed-item signed';
    if (r.appointment_id === currentId) item.style.outline = '2px solid var(--primary, #1f6feb)';
    const label = r.is_addendum ? 'Addendum' : 'Original';
    item.innerHTML = `
      <div class="ft">
        <span><b></b> · <span class="hf-pill brand"><span class="hf-dot"></span></span></span>
        <span class="hf-muted"></span>
      </div>
      <div class="fm hf-muted"></div>`;
    item.querySelector('b').textContent = fmtTs(r.signed_at);
    item.querySelectorAll('.hf-pill')[0].lastChild.textContent = ' ' + label;
    item.querySelectorAll('.hf-muted')[0].textContent = r.appointment_id === currentId ? '(este)' : '';
    item.querySelector('.fm').textContent = r.addendum_reason || '';
    list.appendChild(item);
  }
  card.appendChild(list);
  return card;
}

function renderFeed(feed, currentId) {
  const section = document.createElement('div');
  section.className = 'hf-card';
  const h3 = document.createElement('h3');
  h3.style.cssText = 'margin:0 0 10px;font-size:14px;';
  h3.textContent = 'Encuentros anteriores del paciente';
  section.appendChild(h3);

  const rows = (feed || []).filter(r => r.appointment_id !== currentId);
  if (!rows.length) {
    const m = document.createElement('div');
    m.className = 'hf-muted';
    m.textContent = 'No hay encuentros previos.';
    section.appendChild(m);
    return section;
  }
  const list = document.createElement('div');
  list.className = 'hf-feed';
  for (const r of rows.slice(0, 10)) {
    const item = document.createElement('div');
    item.className = 'hf-feed-item' + (r.is_signed ? ' signed' : '');
    const dx = Array.isArray(r.clinical_json?.diagnoses) ? r.clinical_json.diagnoses.join(', ') : '';
    item.innerHTML = `
      <div class="ft">
        <span><b></b> · <span class="hf-muted"></span></span>
        <span class="hf-pill ${r.is_signed ? 'ok' : 'warn'}"><span class="hf-dot"></span> ${r.is_signed ? 'Firmado' : 'Sin firmar'}</span>
      </div>
      <div class="fm"></div>`;
    item.querySelector('b').textContent = fmtDate(r.appointment_date);
    item.querySelector('.hf-muted').textContent = r.ars_name || '—';
    const fm = item.querySelector('.fm');
    const parts = [];
    if (dx) parts.push(`Dx: ${dx}`);
    if (r.claim_folio) parts.push(`Reclamación ${r.claim_folio} · ${r.claim_status || '—'}`);
    if (r.line_amount_dop) parts.push(`DOP ${Number(r.line_amount_dop).toLocaleString('es-DO', { minimumFractionDigits: 2 })}`);
    fm.textContent = parts.join(' · ') || '—';
    list.appendChild(item);
  }
  section.appendChild(list);
  return section;
}
