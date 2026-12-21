/** SOFA · 4.7.0 · Dos pasos al entrar (SEG-05, parte de pantalla). Falla cerrado: si no se puede comprobar, no se entra.
 *  1) Si la cuenta tiene un factor TOTP verificado y esta sesión todavía es aal1, se pide el código (aal2) antes de cargar nada.
 *  2) Si el personal de SOFA no tiene factor y el Super Admin encendió «exigir dos pasos» (app_settings.require_staff_mfa),
 *     se le guía para inscribirlo antes de entrar.
 *  Se usa desde js/app.js: ambas funciones devuelven true cuando ya dibujaron una pantalla y el arranque debe detenerse.
 *  5.72.0 · El antiguo checkbox "Confiar en este equipo" pre-marcado se reemplaza por una
 *   pantalla propia DESPUÉS de verificar el código, con dos botones grandes "Sí, confiar" /
 *   "No, pedir el código cada vez". El checkbox tenía 0 adopción (0 trusted_devices en
 *   producción pese a 5 usuarios con TOTP). */
import { supabase, h, note } from '../services/iter18.js';
import { mfaState, verifyStep, render as seguridad } from './seguridad.js';
import { isStaff } from '../utils/permissions.js';
import { noteMfaEntryWithoutTrust, resetMfaEntryCounter } from '../utils/trusted-nudge.js';

const card = (...kids) => h('div', { class: 'auth-wrap' }, h('div', { class: 'auth-card', role: 'region', 'aria-label': 'Verificación en dos pasos' }, ...kids));
const botones = (onSalir, extra) => h('div', { class: 'i18-actions' }, extra || null, h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: onSalir }, 'Cerrar sesión'));

function bloqueo(app, titulo, texto, { onRetry, onSalir }) {
  app.replaceChildren(card(h('h1', {}, titulo), note(texto, 'error'),
    botones(onSalir, h('button', { class: 'i18-btn', type: 'button', onclick: onRetry }, 'Reintentar'))));
}

/** Paso 1 · antes de cargar el perfil: pedir el código si la cuenta tiene factor verificado.
 *  5.50.0 · Si este equipo es de confianza (trusted device vigente), se salta el código y
 *  se arranca directo. El servidor valida el token del header x-sofa-trusted-device via
 *  app.mfa_ok(), que ya cuenta como AAL2 para is_active_user y todas las RPCs sensibles. */
export async function pedirCodigo(app, { onSalir }) {
  let st;
  try { st = await mfaState(); }
  catch (_) {
    bloqueo(app, 'No se pudo comprobar la verificación en dos pasos', 'Por seguridad no se abre el sistema sin comprobarla. Revise su conexión y pulse «Reintentar»; si sigue igual, avise al Administrador.', { onRetry: () => location.reload(), onSalir });
    return true;
  }
  if (!st.factor || st.current === 'aal2') return false;

  // Trusted device: si el servidor confirma que esta sesión salta MFA, no pedimos código.
  try {
    const { myMfaOk } = await import('../services/auth-devices.js');
    if (await myMfaOk()) return false;
  } catch (_) { /* si falla el chequeo, pedimos MFA (falla cerrado) */ }

  const caja = h('div');
  app.replaceChildren(card(h('h1', {}, 'Verificación en dos pasos'),
    note('Escriba el código de 6 dígitos que muestra su app autenticadora para entrar a SOFA.'),
    caja, botones(onSalir)));

  verifyStep(caja, st.factor.id, async () => {
    // 5.72.0 · Pantalla propia para decidir si confiar en este equipo. Dos botones
    //  grandes (sí/no), no un checkbox. Tras elegir, recargamos.
    mostrarPreguntaConfianza(app, { onSalir });
  });
  return true;
}

/** 5.72.0 · Pantalla intermedia tras verificar MFA. Pregunta explícita con dos CTAs
 *  grandes. Si el usuario elige "Sí, confiar": registramos el trusted device y
 *  reseteamos el contador del nudge. Si elige "No, pedir siempre": incrementamos
 *  el contador del nudge y recargamos. En ambos casos acabamos con location.reload()
 *  para que la aplicación arranque con la sesión ya aal2 (y, si aplica, con el
 *  trusted token en localStorage).
 *
 *  Falla segura: si registrar el device falla por red o por el servidor, igual
 *  recargamos — el usuario ya verificó aal2 y la app puede abrir. El dispositivo
 *  no queda marcado como de confianza, lo cual es el estado seguro por defecto. */
function mostrarPreguntaConfianza(app, { onSalir }) {
  const titulo = h('h1', {}, 'Verificación completada');
  const intro = note('¿Quieres confiar en este equipo para no volver a pedirte el código los próximos 60 días?');

  const explica = h('ul', { style: 'margin:12px 0 18px;padding-left:20px;color:#5b6674;font-size:13px;line-height:1.55' },
    h('li', {}, 'Sólo marca este equipo si es ', h('b', {}, 'tu equipo personal'), ' — no uno compartido con otras personas.'),
    h('li', {}, 'Para acciones críticas (cambios de roles, facturas, honorarios, plan, etc.) SOFA ', h('b', {}, 'seguirá pidiendo el código'), ' aunque confíes en el equipo.'),
    h('li', {}, 'Podrás revocar la confianza cuando quieras desde ', h('b', {}, 'Mi cuenta › Seguridad'), '.'));

  const btnSi = h('button', {
    class: 'i18-btn', type: 'button',
    style: 'width:100%;padding:14px 16px;font-size:15px;font-weight:600;background:#223A5D;color:#fff;border:none;border-radius:10px;cursor:pointer;margin-bottom:10px'
  }, 'Sí, confiar en este equipo (60 días)');

  const btnNo = h('button', {
    class: 'i18-btn i18-sec', type: 'button',
    style: 'width:100%;padding:13px 16px;font-size:14px;background:#fff;color:#223A5D;border:1px solid #d8dde3;border-radius:10px;cursor:pointer'
  }, 'No, pedir el código cada vez');

  const msg = h('div', { 'aria-live': 'polite', style: 'min-height:1.2em;font-size:13px;color:#5b6674;margin-top:10px' });

  async function confiar() {
    btnSi.disabled = true;
    btnNo.disabled = true;
    msg.textContent = 'Registrando este equipo…';
    try {
      const [{ registerTrustedDevice }, { promoteSessionToPersistent }, { describeDevice }] = await Promise.all([
        import('../services/auth-devices.js'),
        import('../supabase.js'),
        import('../utils/user-agent.js'),
      ]);
      const label = describeDevice(navigator.userAgent).slice(0, 80);
      const row = await registerTrustedDevice(label, navigator.userAgent);
      if (row?.device_token) promoteSessionToPersistent(row.device_token);
      resetMfaEntryCounter();
      msg.textContent = 'Listo. Entrando a SOFA…';
    } catch (e) {
      console.warn('SOFA · no se pudo registrar equipo de confianza', e);
      msg.textContent = 'No se pudo marcar el equipo como de confianza, pero ya entraste. Puedes reintentar desde Mi cuenta › Seguridad.';
    } finally {
      setTimeout(() => location.reload(), 500);
    }
  }

  function noConfiar() {
    btnSi.disabled = true;
    btnNo.disabled = true;
    try { noteMfaEntryWithoutTrust(); } catch (_) { /* best-effort: el counter es un nudge, no bloquea */ }
    msg.textContent = 'Entrando a SOFA…';
    setTimeout(() => location.reload(), 150);
  }

  btnSi.addEventListener('click', confiar);
  btnNo.addEventListener('click', noConfiar);

  app.replaceChildren(card(
    titulo, intro, explica,
    h('div', { style: 'margin-top:8px' }, btnSi, btnNo),
    msg,
    h('div', { class: 'i18-actions', style: 'margin-top:14px' },
      h('button', { class: 'i18-btn i18-sec', type: 'button', onclick: onSalir, style: 'font-size:13px' }, 'Cerrar sesión'))
  ));
}

/** Paso 2 · ya con el rol: el personal sin factor debe inscribirlo cuando el servidor lo exige. */
export async function exigirInscripcion(app, role, { onSalir }) {
  if (!isStaff(role)) return false;
  let exige;
  try {
    const { data, error } = await supabase.from('app_settings').select('require_staff_mfa').limit(1).maybeSingle();
    if (error) throw error;
    exige = !!(data && data.require_staff_mfa);
  } catch (_) {
    bloqueo(app, 'No se pudo leer la política de seguridad', 'Por seguridad no se abre el sistema sin comprobarla. Pulse «Reintentar»; si sigue igual, avise al Administrador.', { onRetry: () => location.reload(), onSalir });
    return true;
  }
  if (!exige) return false;
  let st;
  try { st = await mfaState(); }
  catch (_) { bloqueo(app, 'No se pudo comprobar la verificación en dos pasos', 'Pulse «Reintentar»; si sigue igual, avise al Administrador.', { onRetry: () => location.reload(), onSalir }); return true; }
  if (st.factor) return st.current !== 'aal2' ? pedirCodigo(app, { onSalir }) : false;
  const caja = h('div');
  const seguir = h('button', { class: 'i18-btn', type: 'button' }, 'Ya la activé, continuar');
  const msg = h('div', { 'aria-live': 'polite' });
  seguir.addEventListener('click', async () => {
    try { const s = await mfaState(); if (s.factor && s.current === 'aal2') location.reload(); else msg.replaceChildren(note('Todavía falta verificar el código en la sección de arriba. Termine los pasos y vuelva a pulsar «Continuar».', 'error')); }
    catch (e) { msg.replaceChildren(note('No se pudo comprobar. Recargue la página e intente de nuevo.', 'error')); }
  });
  app.replaceChildren(card(h('h1', {}, 'Active la verificación en dos pasos'),
    note('SOFA exige la verificación en dos pasos al personal. Instale una app autenticadora (Google Authenticator, Microsoft Authenticator o Authy), escanee el código QR y escriba el código de 6 dígitos. Solo se hace una vez.'),
    caja, msg, botones(onSalir, seguir)));
  seguridad(caja);
  return true;
}
