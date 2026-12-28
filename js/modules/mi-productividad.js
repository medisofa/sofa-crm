/** SOFA · 5.9.0 · Médico · «Mi productividad»: cuánto produzco, mi ticket promedio y mi tasa de glosa,
 *  por ARS o por procedimiento, en el período que elija. Síntesis sobre public.profitability (ya probada). */
import { rpc, h, money, pct, num, kpi, table, note, guarded, clientOptions, clientName, monthNow, monthToDate } from '../services/iter18.js';
import { reportNavigation, reportBars } from './medical-report-ui.js';
import { openPrint, fillPrint } from '../utils/print-doc.js';

export async function render(root, ctx = {}) {
  root.replaceChildren();
  const out = h('div', { 'aria-live': 'polite' });
  const clientSel = h('select', { 'aria-label': 'Consultorio' });
  const clientLbl = h('label', {}, 'Consultorio ', clientSel);   // 5.22.0: se esconde si hay uno solo
  const desde = h('input', { type: 'month', 'aria-label': 'Desde' });
  const hasta = h('input', { type: 'month', value: monthNow(), max: monthNow(), 'aria-label': 'Hasta' });
  const grupo = h('select', { 'aria-label': 'Agrupar por' }, h('option', { value: 'ars' }, 'Por ARS'), h('option', { value: 'procedimiento' }, 'Por procedimiento'), h('option', { value: 'provider' }, 'Por médico'));
  const printBtn = h('button', { class: 'i18-btn i18-sec', type: 'button', disabled: true, title: 'Genera un documento imprimible con el resumen de productividad.' }, '📄 Imprimir');
  let lastD = null; let lastRango = '';
  // por defecto, últimos 3 meses
  { const d = new Date(); d.setDate(1); d.setMonth(d.getMonth() - 2); desde.value = `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}`; }

  function lastDay(iso) { const [y, m] = iso.split('-').map(Number); return new Date(Date.UTC(y, m, 0)).toISOString().slice(0, 10); }

  async function load() {
    // Cada petición conserva su propio destino si el usuario cambia el filtro.
    const result = h('div', {});
    out.replaceChildren(result);
    if (!clientSel.value) { result.replaceChildren(note('No hay consultorios disponibles para tu usuario.')); return; }
    lastD = null;
    printBtn.disabled = true;
    if (!desde.value || !hasta.value || desde.value > hasta.value || hasta.value > hasta.max) {
      result.replaceChildren(note('Elija un período válido hasta el mes actual.', 'error'));
      return;
    }
    const d = await guarded(result, () => rpc('profitability', { p_org: clientSel.value, p_from: monthToDate(desde.value), p_to: lastDay(hasta.value), p_group: grupo.value }));
    if (!d || result.parentNode !== out) return;
    lastD = d; lastRango = rango(desde.value, hasta.value);
    result.replaceChildren(view(d, lastRango)); printBtn.disabled = false;
  }
  [clientSel, desde, hasta, grupo].forEach((el) => el.addEventListener('change', load));
  printBtn.addEventListener('click', () => {
    if (!lastD) return;
    const w = openPrint();
    if (!w) return;
    const fecha = new Date().toLocaleDateString('es-DO', { year: 'numeric', month: 'long', day: 'numeric' });
    const t = lastD.totals || {}, rows = Array.isArray(lastD.rows) ? lastD.rows : [];
    const esArs = lastD.group === 'ars', esMedico = lastD.group === 'provider';
    const etiq = esArs ? 'ARS' : esMedico ? 'Médico' : 'Procedimiento';
    const blocks = [
      { table: { head: ['Concepto', 'Valor'], rows: [
        ['Servicios reclamados', num(t.lines)],
        ['Total reclamado', money(t.claimed)],
        ['Ticket promedio', money(promedioTicket(t))],
        ['Tasa de glosa', t.glosa_rate_pct != null ? pct(t.glosa_rate_pct) : '—'],
        ['Total glosado', money(t.glosado)],
      ], right: [1] } },
    ];
    if (rows.length) {
      blocks.push({ h: etiq });
      blocks.push({ table: { head: [etiq, 'Reclam.', 'Reclamado', 'Ticket', 'Cobrado', '% cobrado', 'Glosa', 'Días a pago'],
        rows: rows.map((r) => [
          (esArs ? r.ars : esMedico ? (r.provider || r.doctor_name) : r.procedure) || '—',
          num(r.lines), money(r.claimed), money(r.avg_ticket), money(r.paid),
          r.collected_pct != null ? pct(r.collected_pct) : '—',
          r.glosa_rate_pct != null ? pct(r.glosa_rate_pct) : '—',
          r.avg_days_to_pay != null ? num(r.avg_days_to_pay) : '—',
        ]), right: [1, 2, 3, 4] } });
    }
    fillPrint(w, `Mi productividad · ${lastRango}`, `Generado el ${fecha}`, blocks);
  });

  root.append(h('div', { class: 'i18-wrap mr-report' },
    reportNavigation(ctx.role, 'mi-productividad'),
    h('h2', {}, 'Mi productividad'),
    h('p', { class: 'i18-sub' }, 'Cuánto produces, tu ticket promedio y tu tasa de glosa, por ARS, por procedimiento o por médico.'),
    h('div', { class: 'i18-bar' }, clientLbl, h('label', {}, 'Desde ', desde), h('label', {}, 'Hasta ', hasta), h('label', {}, 'Ver ', grupo), printBtn),
    out));
  try {
    const cl = await clientOptions();
    cl.forEach((c) => clientSel.append(h('option', { value: c.id }, clientName(c))));
    if (cl.length < 2) clientLbl.hidden = true;   // 5.22.0: no se le pide escogerse a sí mismo de una lista de uno
    await load();
  } catch (e) { out.replaceChildren(note(e.message, 'error')); }
}

const MES_P = ['ene','feb','mar','abr','may','jun','jul','ago','sep','oct','nov','dic'];
const mesCorto = (ym) => { if (!ym) return ''; const [y, m] = ym.split('-').map(Number); return `${MES_P[m - 1]} ${y}`; };
/** 'oct 2026' si es un solo mes, 'ago 2026 a oct 2026' si son varios. */
function rango(a, b) { const x = mesCorto(a), y = mesCorto(b); return !x || !y ? (x || y) : x === y ? x : `${x} a ${y}`; }

function view(d, ventana) {
  const t = d.totals || {}, rows = Array.isArray(d.rows) ? d.rows : [];
  const esArs = d.group === 'ars';
  const esMedico = d.group === 'provider';
  const groupName = (r) => (esArs ? r.ars : esMedico ? (r.provider || r.doctor_name) : r.procedure) || '—';
  const breakdown = esArs ? 'por ARS' : esMedico ? 'por médico' : 'por procedimiento';
  // glosa_rate_pct se expresa en puntos porcentuales (4 equivale a 4 %).
  const gr = t.glosa_rate_pct;
  const glosaRisk = gr == null ? null : gr > 25 ? ['alto', '#861D18', '#F6E7E6'] : gr > 15 ? ['medio', '#8A5A00', '#FBEFD5'] : null;
  return h('div', {},
    h('div', { class: 'i18-kpis' },
      // 5.22.0: el período va EN la tarjeta, no solo en el filtro de arriba.
      kpi('Servicios', num(t.lines), ventana),
      kpi('Reclamado', money(t.claimed), (t.collected_pct != null ? `${pct(t.collected_pct)} cobrado · ` : '') + ventana),
      kpi('Promedio por servicio', money(promedioTicket(t)), ventana),
      kpi('Tasa de glosa', t.glosa_rate_pct != null ? pct(t.glosa_rate_pct) : '—', `${money(t.glosado)} glosado · ${ventana}`)),
    glosaRisk ? h('div', { style: 'margin-bottom:12px' },
      h('span', { style: `padding:4px 12px;border-radius:999px;font-size:12px;font-weight:600;background:${glosaRisk[2]};color:${glosaRisk[1]}` }, `Riesgo de glosa ${glosaRisk[0]} (${pct(gr)})`)) : null,
    reportBars(`Servicios ${breakdown}`, rows.map((r) => ({ label: groupName(r), value: r.lines })), t.lines, num),
    // Son pagos aplicados a las reclamaciones del período. No son ingresos de caja del mes.
    d.group === 'procedimiento' && rows.some((r) => r.paid != null && r.paid !== '')
      ? h('div', {}, reportBars('Cobrado por procedimiento', rows.map((r) => ({ label: groupName(r), value: r.paid })), t.paid, money),
          note('Pagos aplicados a las reclamaciones del período. La fecha de cobro puede ser distinta.')) : null,
    h('h3', {}, `Detalle ${breakdown}`),
    table(
      [{ label: esArs ? 'ARS' : esMedico ? 'Médico' : 'Procedimiento', get: groupName },
       { label: 'Reclam.', right: true, get: (r) => num(r.lines) },
       { label: 'Reclamado', right: true, get: (r) => money(r.claimed) },
       { label: 'Ticket', right: true, get: (r) => money(r.avg_ticket) },
       { label: 'Cobrado', right: true, get: (r) => money(r.paid) },
       { label: '% cobrado', right: true, get: (r) => (r.collected_pct != null ? pct(r.collected_pct) : '—') },
       { label: 'Glosa', right: true, get: (r) => (r.glosa_rate_pct != null ? pct(r.glosa_rate_pct) : '—') },
       { label: 'Días a pago', right: true, get: (r) => (r.avg_days_to_pay != null ? num(r.avg_days_to_pay) : '—') }],
      rows),
    note('«Días a pago» es el promedio de días entre radicar y cobrar. Un ticket que baja o una tasa de glosa que sube te dicen dónde revisar.'));
}
function promedioTicket(t) {
  return Number(t.lines) > 0 && t.claimed != null && t.claimed !== '' ? Number(t.claimed) / Number(t.lines) : null;
}
