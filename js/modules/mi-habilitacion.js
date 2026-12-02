/** SOFA · 5.53.0 · Habilitación vista por el cliente — rediseño "Pulso".
 *
 *  Vista pensada para el médico (no para el staff SOFA): hero del caso con
 *  progreso grande, 4 KPIs con lo importante, panel "Siguiente paso sugerido"
 *  que extrae automáticamente qué debe entregar esta semana, y áreas como
 *  tarjetas colapsables con barra de avance por área.
 *
 *  Compatibilidad total: mismos RPCs (client_habilitation, habilitation_item_submit),
 *  mismo semáforo verde/amarillo/rojo/pendiente, misma impresión de Simulacro y
 *  Mis pendientes, mismo flujo de adjuntar PDF/imagen al bucket
 *  "habilitation-documents". Solo cambia la densidad y jerarquía visual.
 *
 *  El staff SOFA sigue usando habilitation.js (lista general) + habilitation-case.js
 *  (detalle); este módulo solo se renderiza cuando el usuario entra por la ruta
 *  "/mi-habilitacion" o cuando el staff mira la vista "como cliente".
 */
import { rpc, h, fmtDate, note, guarded, clientOptions, clientName } from '../services/iter18.js';
import { openPrint, fillPrint } from '../utils/print-doc.js';
import { sb } from '../supabase.js';
import { compressImage, fileProblem, safeName, sizeLabel } from '../services/documents.js';
import { friendlyError } from '../utils/ui.js';

const ST = { verde: 'Listo', amarillo: 'Corregible (menos de 15 días)', rojo: 'Requiere inversión u obra', pendiente: 'Pendiente' };
const ST_SHORT = { verde: 'Listo', amarillo: 'Corregible', rojo: 'Requiere obra', pendiente: 'Pendiente' };

/** CSS específico. Se inyecta una sola vez (idempotente por id). */
function ensureStyles() {
  if (document.getElementById('mh-pulso-css')) return;
  const style = document.createElement('style');
  style.id = 'mh-pulso-css';
  style.textContent = `
    .mh-wrap{display:flex;flex-direction:column;gap:16px}
    .mh-head h2{margin:0 0 4px}
    .mh-head .mh-sub{color:var(--muted,#5b6674);font-size:13px}
    .mh-hero{background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:16px;padding:18px 20px;display:flex;flex-direction:column;gap:12px;box-shadow:0 2px 10px rgba(0,0,0,.04)}
    .mh-hero h3{margin:0;font-size:18px;font-weight:700}
    .mh-hero-meta{color:var(--muted,#5b6674);font-size:13px}
    .mh-prog-row{display:flex;align-items:center;gap:14px}
    .mh-prog-row .mh-bar{flex:1}
    .mh-prog-row b{font-size:24px;font-variant-numeric:tabular-nums;color:var(--primary,#0b4f8a);min-width:60px;text-align:right}
    .mh-bar{height:10px;background:var(--bg-pill,#eef0eb);border-radius:999px;overflow:hidden}
    .mh-bar>i{display:block;height:100%;background:linear-gradient(90deg,#a3e635,var(--primary,#0b4f8a));border-radius:999px;transition:width .3s}
    .mh-kpis{display:grid;grid-template-columns:repeat(4,1fr);gap:12px}
    @media(max-width:720px){.mh-kpis{grid-template-columns:repeat(2,1fr)}}
    .mh-kpi{padding:14px 16px;background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:14px;min-height:90px;display:flex;flex-direction:column;justify-content:space-between}
    .mh-kpi .l{font-size:11.5px;color:var(--muted,#5b6674);font-weight:600;text-transform:uppercase;letter-spacing:.5px}
    .mh-kpi .v{font-size:22px;font-weight:700;margin-top:4px;font-variant-numeric:tabular-nums}
    .mh-kpi .h{font-size:11px;color:var(--muted,#5b6674);margin-top:2px}
    .mh-kpi.warn{background:linear-gradient(135deg,var(--card,#fff) 60%,rgba(239,68,68,.08))}
    .mh-kpi.warn .v{color:#dc2626}
    .mh-kpi.date{background:linear-gradient(135deg,var(--card,#fff) 60%,rgba(249,115,22,.08))}
    .mh-kpi.date .v{color:#f97316}
    .mh-kpi.ready{background:linear-gradient(135deg,var(--card,#fff) 60%,rgba(163,230,53,.15))}
    .mh-kpi.ready .v{color:#4d7c0f}
    .mh-kpi.rate .v{color:var(--primary,#0b4f8a)}
    .mh-next{background:var(--sofa-soft,#eaf2fb);border:1px solid var(--primary,#0b4f8a);border-radius:14px;padding:14px 18px}
    .mh-next h4{margin:0 0 6px;font-size:14px;color:var(--primary,#0b4f8a);display:flex;align-items:center;gap:8px}
    .mh-next .mh-next-body{font-size:13px;color:var(--fg,#1d2733)}
    .mh-next ul{list-style:none;margin:10px 0 0;padding:0;display:flex;flex-direction:column;gap:6px}
    .mh-next ul li{padding:8px 10px;background:var(--card,#fff);border-radius:8px;display:flex;align-items:center;gap:8px;font-size:13px}
    .mh-next ul li::before{content:"⚠";color:#dc2626;font-weight:700;flex-shrink:0}
    .mh-next .mh-next-link{font-size:13px;color:var(--primary,#0b4f8a);text-decoration:none;font-weight:600;cursor:pointer;background:none;border:0;padding:0;margin-top:10px;display:inline-block}
    .mh-tools-row{display:flex;gap:8px;flex-wrap:wrap;align-items:center}
    .mh-tools-row .mh-search{flex:1;min-width:200px;padding:9px 14px;border:1px solid var(--border,#e4e6e0);border-radius:999px;background:var(--card,#fff);color:var(--fg,#1d2733);font:inherit;font-size:13.5px}
    .mh-area{background:var(--card,#fff);border:1px solid var(--border,#e4e6e0);border-radius:14px;overflow:hidden}
    .mh-area summary{list-style:none;cursor:pointer;padding:14px 18px;display:flex;align-items:center;gap:12px}
    .mh-area summary::-webkit-details-marker{display:none}
    .mh-area .mh-caret{color:var(--muted,#5b6674);font-size:12px;transition:transform .2s;flex-shrink:0}
    .mh-area[open] .mh-caret{transform:rotate(90deg)}
    .mh-area .mh-area-name{font-weight:700;font-size:14.5px;flex:1}
    .mh-area .mh-area-bar{flex:0 0 100px;height:6px;background:var(--bg-pill,#eef0eb);border-radius:999px;overflow:hidden}
    .mh-area .mh-area-bar>i{display:block;height:100%;background:#a3e635;border-radius:999px}
    .mh-area .mh-area-count{color:var(--muted,#5b6674);font-size:12px;font-variant-numeric:tabular-nums;min-width:42px;text-align:right}
    .mh-items{padding:0 18px 14px;display:flex;flex-direction:column;gap:8px;list-style:none;margin:0}
    .mh-item{display:flex;align-items:flex-start;gap:10px;padding:10px 12px;background:var(--bg,#f4f5f2);border-radius:10px}
    .mh-item .mh-pill{font-size:10.5px;font-weight:700;padding:3px 10px;border-radius:999px;letter-spacing:.3px;flex-shrink:0;margin-top:1px}
    .mh-pill.verde{background:#dcfce7;color:#166534}
    .mh-pill.amarillo{background:#fef3c7;color:#92400e}
    .mh-pill.rojo{background:#fee2e2;color:#991b1b}
    .mh-pill.pendiente{background:#e5e7eb;color:#4b5563}
    .mh-item .mh-body{flex:1;min-width:0}
    .mh-item .mh-body b{font-size:13.5px;font-weight:700;display:block}
    .mh-item .mh-hint{display:block;font-size:12.5px;color:var(--muted,#5b6674);margin-top:3px}
    .mh-item .mh-critical{display:inline-block;color:#dc2626;font-size:11px;font-weight:700;margin-left:8px;padding:1px 6px;background:rgba(239,68,68,.1);border-radius:4px}
    .mh-item .mh-action{display:flex;gap:6px;align-items:center;margin-top:8px;flex-wrap:wrap}
    .mh-item .mh-action input[type=text]{flex:1;min-width:140px;padding:6px 10px;border:1px solid var(--border,#e4e6e0);border-radius:8px;background:var(--card,#fff);color:var(--fg,#1d2733);font:inherit;font-size:12.5px}
    .mh-sofa-note{margin-top:4px;padding:6px 10px;border-radius:6px;background:rgba(180,83,9,.08);color:#b45309;font-size:12px}
    .mh-done{margin-top:6px;font-size:12px;color:var(--muted,#5b6674)}
    .mh-attach-btn{display:inline-block;margin-top:6px}
  `;
  document.head.appendChild(style);
}

export async function render(root, ctx = {}) {
  ensureStyles();
  root.replaceChildren();
  const client = ctx.role === 'client';
  const sel = h('select', { id: 'mh-org' }, h('option', { value: '' }, 'Elija un cliente'));
  const box = h('div', { 'aria-live': 'polite', class: 'mh-wrap' });
  root.append(h('div', { class: 'i18-wrap' },
    h('div', { class: 'mh-head' },
      h('h2', {}, client ? 'Mi habilitación MISPAS' : 'Habilitación vista por el cliente'),
      h('p', { class: 'mh-sub' }, 'Lo que tienes listo, lo que te falta y qué hacer esta semana.')),
    client ? null : h('div', { class: 'i18-bar' }, h('label', { for: 'mh-org' }, 'Cliente', sel)),
    box));

  if (!client) {
    try { (await clientOptions()).forEach((c) => sel.append(h('option', { value: c.id }, clientName(c)))); }
    catch (e) { box.replaceChildren(note(friendlyError(e), 'error')); }
  }

  async function load() {
    const org = client ? ctx.membership?.organization_id : sel.value;
    if (!org) { box.replaceChildren(note(client ? 'No se encontró su consultorio.' : 'Elija un cliente.')); return; }
    const d = await guarded(box, () => rpc('client_habilitation', { p_org: org }));
    if (!d) return;
    if (!d.length) { box.replaceChildren(note(client ? 'No tiene casos de habilitación con SOFA. Si lo necesita, pídalo en «Mi cuenta con SOFA».' : 'El cliente no tiene casos de habilitación.')); return; }
    box.replaceChildren(...d.map((c) => caseCard(c, org)));
  }

  /** Extrae hasta 3 "siguientes pasos" del caso.
   *  Prioridad: rojos críticos → amarillos críticos → rojos → amarillos. */
  function nextSteps(c) {
    const all = (c.areas || []).flatMap((a) => (a.items || []).map((i) => ({ ...i, area: a.area })));
    const open = all.filter((i) => i.status !== 'verde');
    const rank = (i) => {
      if (i.status === 'rojo' && i.critical) return 1;
      if (i.status === 'amarillo' && i.critical) return 2;
      if (i.status === 'rojo') return 3;
      if (i.status === 'amarillo') return 4;
      return 5;
    };
    const top = open.sort((a, b) => rank(a) - rank(b)).slice(0, 3);
    return { items: top, remaining: Math.max(0, open.length - top.length), totalOpen: open.length };
  }

  function nextStepsPanel(c, scrollBox) {
    const { items, remaining, totalOpen } = nextSteps(c);
    if (!totalOpen) {
      return h('div', { class: 'mh-next' },
        h('h4', {}, '✅ Todo listo'),
        h('div', { class: 'mh-next-body' }, 'Todos los requisitos aplicables están en verde. Puedes pedir la inspección cuando MISPAS lo convoque.'));
    }
    const headline = items.some((i) => i.critical)
      ? 'Entrega estos requisitos críticos esta semana para que el caso avance.'
      : items.some((i) => i.status === 'rojo')
        ? 'Prepara estos requisitos; alguno requiere inversión u obra.'
        : 'Corrige estos puntos antes de 15 días para que el expediente siga sano.';
    const titlePrefix = items.some((i) => i.critical) ? '🎯 Siguiente paso crítico' : '🎯 Próximos pasos';
    const link = h('button', { class: 'mh-next-link', type: 'button' },
      remaining > 0 ? `Ver los ${totalOpen} pendientes completos →` : 'Ver todos los pendientes →');
    link.addEventListener('click', () => {
      if (scrollBox) scrollBox.scrollIntoView({ behavior: 'smooth', block: 'start' });
    });
    return h('div', { class: 'mh-next' },
      h('h4', {}, titlePrefix),
      h('div', { class: 'mh-next-body' }, headline),
      h('ul', {}, items.map((i) => h('li', {}, `${i.requirement} · ${i.area}`))),
      link);
  }

  function areaBlock(a, orgId) {
    const total = a.items.length;
    const verde = a.items.filter((i) => i.status === 'verde').length;
    const p = total ? Math.round((100 * verde) / total) : 0;
    const lis = a.items.map((i) => itemRow(i, orgId, a.area));
    const det = h('details', { class: 'mh-area', open: a.items.some((i) => i.status !== 'verde') },
      h('summary', {},
        h('span', { class: 'mh-caret' }, '▸'),
        h('span', { class: 'mh-area-name' }, a.area),
        h('span', { class: 'mh-area-bar', role: 'img', 'aria-label': `${p}% listo` }, h('i', { style: `width:${p}%` })),
        h('span', { class: 'mh-area-count' }, `${verde}/${total}`)),
      h('ul', { class: 'mh-items' }, lis));
    return { det, lis };
  }

  function caseCard(c, orgId) {
    const k = c.counts; const pct = k.applicable ? Math.round((100 * k.verde) / k.applicable) : 0;
    const bloques = (c.areas || []).map((a) => areaBlock(a, orgId));
    const scrollAnchor = h('div');

    // Botones
    const sim = h('button', { class: 'i18-btn i18-sec', type: 'button', title: 'Revisión interna previa a la auditoría oficial. No genera efectos legales ni ante el MISPAS.' }, 'Simulacro de inspección');
    sim.addEventListener('click', () => simulacro(c));
    const pend = h('button', { class: 'i18-btn', type: 'button', title: 'Lista de lo que aún debes preparar o entregar.' }, 'Mis pendientes');
    pend.addEventListener('click', () => pendientes(c));

    // Buscador con filtrado de áreas e items
    const vacio = note('Ningún documento coincide con la búsqueda. Borra el texto para ver todos.');
    vacio.style.display = 'none';
    const buscar = h('input', { type: 'search', class: 'mh-search', placeholder: '🔍 Buscar requisito o documento…', 'aria-label': `Buscar en ${c.name}` });
    buscar.addEventListener('input', () => {
      const q = buscar.value.trim().toLowerCase();
      let total = 0;
      bloques.forEach(({ det, lis }) => {
        let vis = 0;
        lis.forEach((li) => { const ok = !q || (li.dataset.q || '').includes(q); li.style.display = ok ? '' : 'none'; if (ok) vis++; });
        det.style.display = vis ? '' : 'none';
        if (q && vis) det.open = true;
        total += vis;
      });
      vacio.style.display = total ? 'none' : '';
    });

    // Avisos puntuales
    const warnings = [];
    if (c.sofa_reset_note) warnings.push(note(`⚠ Caso reiniciado por SOFA: ${c.sofa_reset_note}`, 'warn'));
    if (c.license_valid_until && c.license_days_left != null && c.license_days_left <= 30) {
      warnings.push(note(`Su licencia de operación vence en ${c.license_days_left} día(s) (${fmtDate(c.license_valid_until)}). Gestione la renovación.`, 'warn'));
    }

    // Hero
    const metaBits = [c.folio, c.type, c.stage_label,
      c.target_date ? `meta ${fmtDate(c.target_date)}` : null,
      c.license_valid_until ? `licencia vence ${fmtDate(c.license_valid_until)}` : null,
      c.pss_code ? `PSS ${c.pss_code}` : null].filter(Boolean).join(' · ');

    const hero = h('div', { class: 'mh-hero' },
      h('h3', {}, c.name),
      h('div', { class: 'mh-hero-meta' }, metaBits),
      h('div', { class: 'mh-prog-row' },
        h('div', { class: 'mh-bar', role: 'img', 'aria-label': `${pct}% listo` }, h('i', { style: `width:${pct}%` })),
        h('b', {}, `${pct}%`)));

    // KPIs
    const criticosAbiertos = k.critical_open || 0;
    const kpiDate = c.target_date
      ? h('div', { class: 'mh-kpi date' },
          h('div', { class: 'l' }, 'Días a la meta'),
          h('div', { class: 'v' }, String(c.days_to_target != null ? c.days_to_target : '—')),
          h('div', { class: 'h' }, fmtDate(c.target_date)))
      : h('div', { class: 'mh-kpi' },
          h('div', { class: 'l' }, 'Fecha meta'),
          h('div', { class: 'v' }, '—'),
          h('div', { class: 'h' }, 'Sin fecha asignada'));

    const kpis = h('div', { class: 'mh-kpis' },
      h('div', { class: 'mh-kpi rate' },
        h('div', { class: 'l' }, 'Avance'),
        h('div', { class: 'v' }, `${pct}%`),
        h('div', { class: 'h' }, `${k.verde} de ${k.applicable} requisitos`)),
      h('div', { class: `mh-kpi ${criticosAbiertos ? 'warn' : ''}` },
        h('div', { class: 'l' }, 'Pendientes críticos'),
        h('div', { class: 'v' }, String(criticosAbiertos)),
        h('div', { class: 'h' }, criticosAbiertos ? 'Requieren tu acción' : 'Sin críticos abiertos')),
      kpiDate,
      h('div', { class: 'mh-kpi ready' },
        h('div', { class: 'l' }, 'Semáforo'),
        h('div', { class: 'v' }, `${k.verde} ✓`),
        h('div', { class: 'h' }, `${k.amarillo} corregibles · ${k.rojo} con obra`)));

    return h('section', { class: 'mh-wrap' },
      hero,
      ...warnings,
      kpis,
      nextStepsPanel(c, scrollAnchor),
      h('div', { class: 'mh-tools-row' }, buscar, sim, pend),
      scrollAnchor,
      vacio,
      ...bloques.map((b) => b.det));
  }

  /** Ítem individual — conserva flujo original (input + adjuntar + "Lo entregué"). */
  function itemRow(i, orgId, area = '') {
    const li = h('li', { class: 'mh-item' });
    li.dataset.q = `${area} ${i.requirement} ${i.hint || ''} ${ST[i.status] || ''}`.toLowerCase();
    li.append(
      h('span', { class: `mh-pill ${i.status}` }, ST_SHORT[i.status] || i.status),
      h('div', { class: 'mh-body' },
        h('b', {}, i.requirement, i.critical ? h('span', { class: 'mh-critical' }, 'crítico') : null),
        i.hint ? h('span', { class: 'mh-hint' }, `Qué entregar: ${i.hint}`) : null,
        i.notes ? h('span', { class: 'mh-hint' }, `SOFA: ${i.notes}`) : null));

    const body = li.querySelector('.mh-body');
    if (!i.submitted_at && i.sofa_reset_note) {
      body.append(h('div', { class: 'mh-sofa-note' }, `💬 Nota de SOFA: "${i.sofa_reset_note}"`));
    }
    if (i.submitted_at) {
      body.append(h('div', { class: 'mh-done' }, `Entregado el ${fmtDate(i.submitted_at)}${i.client_note ? ': ' + i.client_note : ''}`));
      if (i.storage_path && i.file_name) {
        const openBtn = h('button', { class: 'i18-btn i18-sec mh-attach-btn', type: 'button' }, `📎 ${i.file_name}`);
        openBtn.addEventListener('click', async () => {
          openBtn.disabled = true;
          try {
            const { data, error } = await sb().storage.from('habilitation-documents').createSignedUrl(i.storage_path, 120);
            if (error || !data?.signedUrl) throw error || new Error('No se pudo generar el enlace.');
            const win = window.open('', '_blank');
            if (win) { win.opener = null; win.location.href = data.signedUrl; }
            else {
              const p = h('div', { class: 'mh-hint' }, 'No se pudo abrir automáticamente. ',
                h('a', { href: data.signedUrl, target: '_blank', rel: 'noopener noreferrer' }, 'Abrir documento →'));
              body.append(p);
            }
          } catch (err) {
            body.append(note(friendlyError(err), 'error'));
          } finally { openBtn.disabled = false; }
        });
        body.append(openBtn);
      }
    } else if (i.can_submit) {
      const input = h('input', { type: 'text', maxlength: '500', placeholder: 'Qué entregaste y cómo', 'aria-label': `Nota de entrega para ${i.requirement}` });
      const fileInput = h('input', { type: 'file', accept: 'application/pdf,image/jpeg,image/png,image/webp', style: 'display:none', 'aria-label': `Adjuntar archivo para ${i.requirement}` });
      const fileLabel = h('label', { class: 'i18-btn i18-sec', style: 'cursor:pointer' }, '📎 Adjuntar', fileInput);
      const fileStatus = h('span', { class: 'mh-hint', style: 'display:none' });
      fileInput.addEventListener('change', () => {
        const f = fileInput.files[0];
        if (!f) { fileStatus.style.display = 'none'; return; }
        const prob = fileProblem(f);
        fileStatus.textContent = prob ? `⚠ ${prob}` : `📎 ${f.name} · ${sizeLabel(f.size)}`;
        fileStatus.style.display = '';
      });
      const btn = h('button', { class: 'i18-btn', type: 'button' }, 'Lo entregué');
      const errBox = h('div', { 'aria-live': 'polite' });
      btn.addEventListener('click', async () => {
        const val = input.value.trim();
        if (val.length < 5) { input.focus(); errBox.replaceChildren(note('Cuéntanos qué entregaste y cómo (al menos 5 caracteres).', 'error')); return; }
        const f = fileInput.files[0];
        if (f) { const prob = fileProblem(f); if (prob) { errBox.replaceChildren(note(prob, 'error')); return; } }
        btn.disabled = true;
        try {
          let storagePath = null; let storedName = null;
          if (f) {
            const ready = await compressImage(f);
            const path = `clients/${orgId}/${i.id}/${crypto.randomUUID()}-${safeName(ready.name)}`;
            const { error: upErr } = await sb().storage.from('habilitation-documents').upload(path, ready, { contentType: ready.type, upsert: false, cacheControl: '3600' });
            if (upErr) throw upErr;
            storagePath = path; storedName = ready.name;
          }
          await rpc('habilitation_item_submit', { p_item: i.id, p_note: val, p_storage_path: storagePath, p_file_name: storedName });
          await load();
          box.prepend(note('✅ Listo. SOFA revisará tu entrega en las próximas horas.'));
        } catch (err) { btn.disabled = false; errBox.replaceChildren(note(friendlyError(err), 'error')); }
      });
      body.append(h('div', { class: 'mh-action' }, input, fileLabel, fileStatus, btn), errBox);
    }
    return li;
  }

  function pendientes(c) {
    const w = openPrint();
    if (!w) { box.prepend(note('El navegador bloqueó la ventana. Permite ventanas emergentes de SOFA.', 'error')); return; }
    const fecha = new Date().toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' });
    const pct = c.counts?.applicable ? Math.round(100 * (c.counts.verde || 0) / c.counts.applicable) : 0;
    const filas = (c.areas || []).flatMap((a) =>
      a.items.filter((i) => i.status !== 'verde').map((i) => [a.area, i.requirement, i.critical ? 'Sí' : '', ST[i.status] || i.status, i.hint || ''])
    );
    const blocks = [
      { p: `Avance: ${pct}% · ${c.counts?.verde || 0} listos · ${c.counts?.amarillo || 0} corregibles · ${c.counts?.rojo || 0} con obra · ${c.counts?.pendiente || 0} pendientes${c.counts?.critical_open ? ` · ⚠ ${c.counts.critical_open} crítico(s) abiertos` : ''}` },
    ];
    if (!filas.length) {
      blocks.push({ p: '¡Todo listo! Todos los requisitos aplicables están en verde. 🎉' });
    } else {
      blocks.push({ warn: 'Repasa esta lista y prepara la evidencia antes de marcar cada punto como entregado en SOFA.' });
      blocks.push({ table: { head: ['Área', 'Requisito', 'Crítico', 'Estado', 'Qué preparar'], rows: filas } });
    }
    fillPrint(w, `Mis pendientes · ${c.name}`, `${c.type} · ${c.stage_label || ''} · ${fecha}`, blocks);
  }

  async function simulacro(c) {
    const w = openPrint();
    try {
      const s = await rpc('habilitation_mock_inspection', { p_case: c.id });
      const ok = fillPrint(w, `Simulacro de inspección · ${s.name}`, `${s.type} · ${s.stage_label} · ${s.folio || ''} · ${fmtDate(s.generated_on)}`, [
        s.unconfirmed_catalog ? { warn: 'Lista base de SOFA: confirma los requisitos vigentes con el MISPAS antes de la inspección.' } : null,
        { p: 'Recorre el establecimiento con esta lista como lo haría el inspector. Marca cada punto y anota lo que falte.' },
        { table: { head: ['✓', 'Área', 'Requisito', 'Crítico', 'Estado actual', 'Evidencia'], rows: s.items.map((i) => ['☐', i.area, i.requirement, i.critical ? 'Sí' : '', ST[i.status] || i.status, i.hint || '']) } }].filter(Boolean));
      if (!ok) box.prepend(note('El navegador bloqueó la ventana. Permite las ventanas emergentes de SOFA.', 'error'));
    } catch (e) { if (w) w.close(); box.prepend(note(friendlyError(e), 'error')); }
  }

  sel.addEventListener('change', load);
  await load();
}
export default render;
