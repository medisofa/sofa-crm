/** SOFA · 2.0 · Seguridad: verificación en dos pasos (MFA con app autenticadora, TOTP).
 *  La historia clínica puede exigirla por consultorio. Usa Supabase Auth (auth.mfa); no guarda secretos en SOFA.
 *  5.69.0 · Añadida sección "Mis equipos de confianza": lista, renombra y revoca los equipos que
 *  permiten entrar sin el código. Si revocas este equipo, al siguiente login se pedirá el código. */
import { supabase, h, note } from '../services/iter18.js';
import { confirmDialog, toast, friendlyError } from '../utils/ui.js';
import { listMyTrustedDevices, renameTrustedDevice, revokeTrustedDevice, revokeAllMyTrustedDevices } from '../services/auth-devices.js';
import { clearTrustedDevice } from '../supabase.js';

const mfa = () => supabase.auth.mfa;
const err = (e) => (e && e.message) || 'No se pudo completar. Intente de nuevo.';

/** Estado actual: ¿tiene factor verificado? ¿esta sesión ya pasó el segundo paso? */
export async function mfaState() {
  const [{ data: f, error: e1 }, { data: a, error: e2 }] = await Promise.all([mfa().listFactors(), mfa().getAuthenticatorAssuranceLevel()]);
  if (e1 || e2) throw new Error('No se pudo leer la verificación en dos pasos. Recargue la página.');
  const totp = (f?.totp || []).filter((x) => x.status === 'verified');
  return { factor: totp[0] || null, current: a?.currentLevel || 'aal1', next: a?.nextLevel || 'aal1' };
}

/** Pide el código de 6 dígitos y eleva la sesión a aal2. onDone() al terminar. */
export function verifyStep(box, factorId, onDone) {
  const code = h('input', { id: 'mfa-code', inputmode: 'numeric', autocomplete: 'one-time-code', maxlength: '6', pattern: '\\d{6}', placeholder: '000000', style: 'max-width:9rem;font-size:1.2rem;letter-spacing:.2em' });
  const ok = h('button', { class: 'i18-btn', type: 'button' }, 'Verificar');
  const msg = h('div', { 'aria-live': 'polite' });
  async function go() {
    if (!/^\d{6}$/.test(code.value.trim())) { msg.replaceChildren(note('Escriba los 6 números que muestra su app autenticadora.', 'error')); return; }
    ok.disabled = true;
    try {
      const { error } = await mfa().challengeAndVerify({ factorId, code: code.value.trim() });
      if (error) throw error;
      msg.replaceChildren(note('Verificado. Esta sesión ya tiene el segundo paso.', 'ok'));
      onDone && onDone();
    } catch (e) {
      msg.replaceChildren(note(/invalid|expired/i.test(err(e)) ? 'El código no es válido o ya venció. Espere el siguiente código de la app y vuelva a intentar.' : err(e), 'error'));
    } finally { ok.disabled = false; }
  }
  ok.addEventListener('click', go);
  code.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); if (!ok.disabled) go(); } });
  box.replaceChildren(h('div', { class: 'i18-form' }, h('label', { for: 'mfa-code' }, 'Código de 6 dígitos de su app autenticadora'), code, h('div', {}, ok), msg));
  setTimeout(() => code.focus(), 0);
}

export async function render(root) {
  root.replaceChildren();
  const box = h('div', { 'aria-live': 'polite' });
  const devicesBox = h('div');
  root.append(h('h2', {}, 'Seguridad: verificación en dos pasos'),
    note('Con la verificación en dos pasos, además de su contraseña se pide un código de una app autenticadora (Google Authenticator, Microsoft Authenticator, Authy). Protege la historia clínica aunque alguien conozca su contraseña.'),
    box,
    h('div', { style: 'margin-top:24px' },
      h('h2', {}, 'Mis equipos de confianza'),
      note('Un equipo de confianza puede entrar los próximos 60 días sin el código en dos pasos. Para acciones importantes (cambios de roles, asignación de secretaria o médico, cambios de plan, facturas o cambios de honorarios) igual se pedirá el código. Revoca un equipo que ya no uses o que no reconozcas.'),
      devicesBox,
      strictOperationsSection()));
  await Promise.all([draw(), drawDevices(devicesBox)]);

  async function draw() {
    let st;
    try { st = await mfaState(); } catch (e) { box.replaceChildren(note(err(e), 'error')); return; }
    if (st.factor) {
      const verify = h('div');
      const off = h('button', { class: 'i18-btn i18-sec', type: 'button' }, 'Quitar la verificación en dos pasos');
      off.addEventListener('click', async () => {
        if (!await confirmDialog('Quitar verificación en dos pasos', 'Si su consultorio la exige, no podrá abrir la historia clínica hasta activarla de nuevo.', 'Quitar verificación', true)) return;
        const { error } = await mfa().unenroll({ factorId: st.factor.id });
        if (error) { box.prepend(note(/aal2/i.test(err(error)) ? 'Para quitarla primero verifique esta sesión con un código.' : err(error), 'error')); return; }
        draw();
      });
      box.replaceChildren(
        note(`Activada (${st.factor.friendly_name || 'app autenticadora'}). Esta sesión: ${st.current === 'aal2' ? 'verificada con código' : 'solo con contraseña'}.`, 'ok'),
        st.current === 'aal2' ? '' : h('div', {}, h('h3', {}, 'Verificar esta sesión'), verify),
        h('div', { class: 'i18-actions' }, off));
      if (st.current !== 'aal2') verifyStep(verify, st.factor.id, draw);
      return;
    }
    const start = h('button', { class: 'i18-btn', type: 'button' }, 'Activar verificación en dos pasos');
    box.replaceChildren(note('Todavía no está activada.'), h('div', { class: 'i18-actions' }, start));
    start.addEventListener('click', async () => {
      start.disabled = true;
      // Limpia intentos anteriores sin terminar
      const { data: f } = await mfa().listFactors();
      for (const x of (f?.all || []).filter((x) => x.status !== 'verified')) await mfa().unenroll({ factorId: x.id });
      const { data, error } = await mfa().enroll({ factorType: 'totp', friendlyName: 'SOFA ' + new Date().toISOString().slice(0, 10) });
      if (error) { box.replaceChildren(note(/disabled|not enabled/i.test(err(error)) ? 'La verificación en dos pasos no está habilitada en Supabase. El Administrador debe activarla en Authentication › Multi-Factor (TOTP).' : err(error), 'error')); return; }
      const verify = h('div');
      box.replaceChildren(
        h('ol', {}, h('li', {}, 'Abra su app autenticadora y escanee este código QR.'),
          h('li', {}, 'Si no puede escanear, escriba esta clave en la app: ', h('code', {}, data.totp.secret)),
          h('li', {}, 'Escriba abajo el código de 6 dígitos que aparece en la app.')),
        h('img', { src: data.totp.qr_code, alt: 'Código QR para la app autenticadora', width: '200', height: '200', style: 'background:#fff;padding:8px;border-radius:8px' }),
        verify);
      verifyStep(verify, data.id, draw);
    });
  }
}

/** 5.72.0 · Sección expandible con las 14 operaciones STRICT (requieren aal2
 *  REAL — el código en dos pasos — aunque el equipo sea de confianza). La lista
 *  es la definida en supabase/migrations/20261212_mfa_fresh_strict_gate.sql y
 *  ampliada en migraciones de la semana del 2026-12-15. Si cambias esa lista en
 *  base, actualiza también este bloque para que el usuario sepa qué esperar. */
function strictOperationsSection() {
  const group = (titulo, items) =>
    h('div', { style: 'margin-top:10px' },
      h('div', { style: 'font-weight:600;color:#1d2733;margin-bottom:4px;font-size:13px' }, titulo),
      h('ul', { style: 'margin:0;padding-left:20px;color:#5b6674;font-size:13px;line-height:1.55' },
        ...items.map((t) => h('li', {}, t))));

  const details = h('details', { style: 'margin-top:16px;padding:12px 16px;background:var(--card-muted,#f7f9fb);border:1px solid var(--line,#e2e7ed);border-radius:10px' },
    h('summary', { style: 'cursor:pointer;font-weight:600;color:#1d2733;font-size:14px;outline:none' },
      'Operaciones que SIEMPRE piden el código de dos pasos (14)'),
    h('p', { style: 'margin:10px 0 6px;color:#5b6674;font-size:13px;line-height:1.5' },
      'Aunque este equipo sea de confianza, para estas acciones SOFA te pedirá el código de tu app autenticadora justo antes de ejecutarlas. Si cancelas el código, la acción no se hace.'),
    group('Personal y accesos', [
      'Asignar o cambiar el rol de un usuario.',
      'Revocar accesos de un usuario.',
      'Reparar accesos (resincronizar roles tras un cambio en caliente).',
      'Editar el perfil de otro usuario (nombre, teléfono).',
      'Activar o desactivar un usuario.',
    ]),
    group('Secretaria y plan del cliente', [
      'Cambiar el alcance (scope) de una secretaria.',
      'Asignar un plan comercial a un cliente.',
    ]),
    group('Fiscal', [
      'Cambiar el sistema fiscal del cliente.',
    ]),
    group('Honorarios destructivos', [
      'Reiniciar los honorarios de un médico.',
      'Limpiar el ledger de honorarios.',
      'Cambiar el esquema de honorarios (modo, porcentaje o fijo).',
    ]),
    group('Facturas SOFA', [
      'Crear una factura SOFA.',
      'Cambiar el NCF de una factura.',
      'Anular una factura.',
    ]));

  return details;
}

/** 5.69.0 · Lista y controla los trusted devices del usuario. */
async function drawDevices(box) {
  box.replaceChildren(note('Cargando equipos de confianza…'));
  let rows;
  try { rows = await listMyTrustedDevices(); }
  catch (e) { box.replaceChildren(note('No se pudo cargar la lista de equipos. ' + friendlyError(e), 'error')); return; }
  if (!rows || !rows.length) {
    box.replaceChildren(note('Todavía no tienes equipos de confianza. Al iniciar sesión y verificar tu código, SOFA te preguntará si quieres confiar en este equipo para no volver a pedir el código durante 60 días.'));
    return;
  }
  const items = rows.map((d) => renderDevice(d, box));
  const revokeAllBtn = h('button', { class: 'i18-btn i18-sec', type: 'button', style: 'margin-top:12px' },
    `Revocar todos (${rows.length})`);
  revokeAllBtn.addEventListener('click', async () => {
    if (!await confirmDialog(
      'Revocar todos los equipos de confianza',
      'Todos los equipos (incluido este, si lo marcaste) volverán a pedir el código en dos pasos al próximo login. Úsalo si perdiste un equipo o sospechas que alguien más entró.',
      'Revocar todos', true)) return;
    try {
      const n = await revokeAllMyTrustedDevices('user_revoke_all');
      clearTrustedDevice();   // limpia este equipo también
      toast(`Se revocaron ${n} equipo(s). Al próximo login se pedirá el código.`);
      await drawDevices(box);
    } catch (e) { toast(friendlyError(e)); }
  });
  box.replaceChildren(h('div', { class: 'devices' }, ...items), h('div', { class: 'i18-actions', style: 'justify-content:flex-end' }, revokeAllBtn));
}

function renderDevice(d, container) {
  const left = Math.max(0, Number(d.days_left || 0));
  const title = d.label || d.user_agent || 'Equipo sin nombre';
  const metaLines = [];
  metaLines.push(`Activo. Vence en ${left} día${left === 1 ? '' : 's'}.`);
  if (d.user_agent && d.label) metaLines.push(d.user_agent);
  const row = h('div', { class: 'card', style: 'padding:14px;margin-top:10px;display:flex;gap:12px;align-items:flex-start;flex-wrap:wrap' });
  const info = h('div', { style: 'flex:1 1 220px;min-width:0' },
    h('div', { style: 'display:flex;gap:8px;align-items:center;flex-wrap:wrap' },
      h('b', { style: 'overflow-wrap:anywhere' }, title),
      d.is_current ? h('span', { class: 'badge', style: 'background:#223A5D;color:#fff;padding:2px 8px;border-radius:12px;font-size:11px' }, 'Este equipo') : ''),
    ...metaLines.map((t) => h('div', { class: 'small muted' }, t)));
  const rename = h('button', { class: 'btn sm', type: 'button' }, 'Renombrar');
  rename.addEventListener('click', async () => {
    const next = prompt('Nombre del equipo', d.label || '');
    if (next === null) return;
    try { await renameTrustedDevice(d.id, next); toast('Nombre actualizado.'); await drawDevices(container); }
    catch (e) { toast(friendlyError(e)); }
  });
  const revoke = h('button', { class: 'btn sm danger', type: 'button' }, 'Revocar');
  revoke.addEventListener('click', async () => {
    const title2 = d.is_current ? 'Revocar este equipo' : `Revocar «${d.label || 'Equipo'}»`;
    const text = d.is_current
      ? 'Este equipo dejará de ser de confianza. La próxima vez que entres te pedirá el código en dos pasos.'
      : 'Ese equipo dejará de ser de confianza. La próxima vez que inicie sesión le pedirá el código en dos pasos.';
    if (!await confirmDialog(title2, text, 'Revocar', true)) return;
    try {
      await revokeTrustedDevice(d.id);
      if (d.is_current) clearTrustedDevice();   // también limpiar storage local de este equipo
      toast('Equipo revocado.');
      await drawDevices(container);
    } catch (e) { toast(friendlyError(e)); }
  });
  row.append(info, h('div', { class: 'i18-actions', style: 'margin:0;gap:8px' }, rename, revoke));
  return row;
}
