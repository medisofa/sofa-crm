import { passwordMfaReady } from './utils/password-mfa.js';
/**
 * SOFA · Pantalla de acceso (login.html)
 * Modos: iniciar sesión · recuperar contraseña · definir nueva contraseña.
 */
import { APP_VERSION } from './version.js';
import { CONFIG } from './config.js';
import { sb, configProblem } from './supabase.js';
import { html, render, raw, $ } from './utils/dom.js';
import { friendlyError, busy, fieldError } from './utils/ui.js';
import { isEmail, passwordProblem } from './utils/validation.js';

// Se lee ANTES de iniciar Supabase, que limpia el hash del enlace de recuperación
const HASH = new URLSearchParams(location.hash.replace(/^#/, ''));
const IS_RECOVERY = HASH.get('type') === 'recovery';
const IS_INVITE = HASH.get('type') === 'invite';
const LINK_ERROR = HASH.get('error_description');
const REASON = new URLSearchParams(location.search).get('motivo');
const REASONS = {
  inactividad: ['info', 'Tu sesión se cerró por inactividad. Vuelve a entrar para continuar.'],
  sesion: ['info', 'Tu sesión terminó. Inicia sesión de nuevo.'],
  salida: ['ok', 'Cerraste sesión correctamente.'],
  'sin-acceso': ['warn', 'Tu usuario no tiene acceso activo a SOFA.']
};

const card = document.getElementById('card');
const shell = (body) => html`<div class="logo"><img class="logo-full" src="assets/brand/sofa-logo.png" alt="SOFA · Soluciones de Facturación Médica" width="992" height="321"></div>${body}<p class="auth-foot">v${APP_VERSION} · Acceso exclusivo para personal y clientes autorizados</p>`;
const note = (kind, text) => html`<div class="note ${kind}" role="status">${text}</div>`;
const EYE_ON = '<svg class="ico-on" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8Z"/><circle cx="12" cy="12" r="3"/></svg>';
const EYE_OFF = '<svg class="ico-off" width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M9.9 4.24A10.94 10.94 0 0 1 12 4c7 0 11 8 11 8a18.5 18.5 0 0 1-2.16 3.19m-3.22 2.76A10.94 10.94 0 0 1 12 20c-7 0-11-8-11-8a18.5 18.5 0 0 1 4.22-5.94"/><path d="M9.88 9.88a3 3 0 1 0 4.24 4.24"/><line x1="1" y1="1" x2="23" y2="23"/></svg>';
const pwField = (id, label, auto) => html`<div class="field"><label for="${id}">${label}</label><div class="pw-wrap"><input id="${id}" type="password" autocomplete="${auto}" required minlength="10">${raw(`<button type="button" class="pw-toggle" data-toggle="${id}" aria-pressed="false" aria-label="Mostrar contraseña">${EYE_ON}${EYE_OFF}</button>`)}</div></div>`;

function bindToggles() {
  card.querySelectorAll('[data-toggle]').forEach((b) => b.addEventListener('click', () => {
    const i = document.getElementById(b.dataset.toggle); const show = i.type === 'password';
    i.type = show ? 'text' : 'password';
    b.classList.toggle('is-visible', show);
    b.setAttribute('aria-pressed', String(show));
    b.setAttribute('aria-label', show ? 'Ocultar contraseña' : 'Mostrar contraseña');
  }));
}

/** Avisa si Bloq Mayús está activado mientras se escribe la contraseña */
function watchCapsLock(input) {
  const field = input.closest('.field');
  let hint = null;
  const check = (e) => {
    const on = typeof e.getModifierState === 'function' && e.getModifierState('CapsLock');
    if (on && !hint) { hint = document.createElement('div'); hint.className = 'cap-hint'; hint.textContent = '⇪ Bloq Mayús está activado.'; field.appendChild(hint); }
    else if (!on && hint) { hint.remove(); hint = null; }
  };
  input.addEventListener('keydown', check);
  input.addEventListener('keyup', check);
  input.addEventListener('blur', () => { hint?.remove(); hint = null; });
}

/** Pinta una vista en la tarjeta con una pequeña transición de entrada */
function show(tpl) {
  card.classList.remove('enter');
  render(card, tpl);
  void card.offsetWidth;
  card.classList.add('enter');
}

function loginView(message) {
  show(shell(html`
    <h1>Iniciar sesión</h1><p class="lead">Entra con el correo y la contraseña que te asignó SOFA.</p>
    ${message || ''}
    <form id="f" novalidate>
      <div class="field"><label for="email">Correo electrónico</label><input id="email" type="email" autocomplete="username" inputmode="email" required></div>
      ${pwField('password', 'Contraseña', 'current-password')}
      <label class="field chk" style="display:flex;gap:8px;align-items:flex-start;margin-top:4px;cursor:pointer">
        <input type="checkbox" id="trust" style="margin-top:3px">
        <span style="font-size:13px;line-height:1.4;color:var(--muted,#5b6674)">
          <b style="color:var(--fg,#1d2733)">Confiar en este equipo (60 días)</b><br>
          No vuelvas a pedirme la verificación en dos pasos ni cerrar sesión en este dispositivo. Solo marca si es tu equipo personal.
        </span>
      </label>
      <div id="msg" aria-live="assertive"></div>
      <button class="btn primary block" type="submit">Entrar</button>
    </form>
    <p class="auth-switch"><button class="btn link" id="forgot" type="button">¿Olvidaste tu contraseña?</button></p>`));
  bindToggles();
  watchCapsLock($('#password'));
  $('#email').focus();
  $('#forgot').onclick = () => forgotView($('#email').value);
  $('#f').onsubmit = async (e) => {
    e.preventDefault();
    const email = $('#email'), pw = $('#password'), trust = $('#trust');
    fieldError(email, isEmail(email.value) ? null : 'Escribe un correo válido.');
    fieldError(pw, pw.value ? null : 'Escribe tu contraseña.');
    if (!isEmail(email.value) || !pw.value) return;
    // 5.50.0 · Guardar la intención de confiar en el equipo. Si el usuario completa MFA
    // después (en entrada-mfa.js), ahí se consume este flag para registrar el dispositivo
    // y migrar la sesión a localStorage. Si no completa MFA, la intent queda en
    // sessionStorage y se pierde al cerrar el navegador: no hace daño.
    try {
      if (trust?.checked) window.sessionStorage.setItem('sofa-intent-trust', '1');
      else window.sessionStorage.removeItem('sofa-intent-trust');
    } catch (_) { /* privacy mode: no pasa nada, no se marca el equipo */ }
    await busy(e.submitter || $('#f button[type=submit]'), async () => {
      const { error } = await sb().auth.signInWithPassword({ email: email.value.trim(), password: pw.value });
      if (error) { render($('#msg'), note('bad', friendlyError(error))); pw.select(); return; }
      location.replace('index.html');
    });
  };
}

function forgotView(prefill = '') {
  show(shell(html`
    <h1>Recuperar contraseña</h1><p class="lead">Te enviaremos un enlace para crear una contraseña nueva.</p>
    <form id="f" novalidate>
      <div class="field"><label for="email">Correo electrónico</label><input id="email" type="email" autocomplete="username" required value="${prefill}"></div>
      <div id="msg" aria-live="assertive"></div>
      <button class="btn primary block" type="submit">Enviar enlace</button>
    </form>
    <p class="auth-switch"><button class="btn link" id="back" type="button">Volver a iniciar sesión</button></p>`));
  $('#email').focus();
  $('#back').onclick = () => loginView();
  $('#f').onsubmit = async (e) => {
    e.preventDefault();
    const email = $('#email');
    if (!isEmail(email.value)) { fieldError(email, 'Escribe un correo válido.'); return; }
    fieldError(email, null);
    await busy(e.submitter || $('#f button[type=submit]'), async () => {
      const redirectTo = new URL('login.html', location.href).href.split('#')[0].split('?')[0];
      const { error } = await sb().auth.resetPasswordForEmail(email.value.trim(), { redirectTo });
      // Mismo mensaje exista o no el correo (evita revelar quién tiene cuenta)
      if (error && !/rate|too many/i.test(error.message)) console.warn(error);
      render($('#msg'), error && /rate|too many/i.test(error.message)
        ? note('warn', friendlyError(error))
        : note('ok', 'Si el correo está registrado, recibirás un enlace en unos minutos. Revisa también la carpeta de spam.'));
    });
  };
}

function resetView(invite = false) {
  show(shell(html`
    <h1>${invite ? 'Bienvenido a SOFA' : 'Crear contraseña nueva'}</h1><p class="lead">${invite ? 'Te invitaron a SOFA. Crea tu contraseña para entrar: ' : ''}Usa al menos 10 caracteres, combinando letras y números.</p>
    <form id="f" novalidate>
      ${pwField('p1', 'Contraseña nueva', 'new-password')}
      ${pwField('p2', 'Repite la contraseña', 'new-password')}
      <div id="msg" aria-live="assertive"></div>
      <button class="btn primary block" type="submit">Guardar contraseña</button>
    </form>`));
  bindToggles();
  watchCapsLock($('#p1')); watchCapsLock($('#p2'));
  $('#p1').focus();
  $('#f').onsubmit = async (e) => {
    e.preventDefault();
    const p1 = $('#p1'), p2 = $('#p2');
    const prob = passwordProblem(p1.value);
    fieldError(p1, prob); fieldError(p2, !prob && p1.value !== p2.value ? 'Las contraseñas no coinciden.' : null);
    if (prob || p1.value !== p2.value) return;
    await busy(e.submitter || $('#f button[type=submit]'), async () => {
      if (!(await passwordMfaReady($('#msg')))) return;
      const { error } = await sb().auth.updateUser({ password: p1.value });
      if (error) { render($('#msg'), note('bad', friendlyError(error))); return; }
      history.replaceState(null, '', 'login.html');
      render($('#msg'), note('ok', 'Contraseña actualizada. Entrando…'));
      setTimeout(() => location.replace('index.html'), 900);
    });
  };
}

async function start() {
  const problem = configProblem();
  if (problem) { render(card, shell(html`<h1>Configuración pendiente</h1>${note('warn', problem)}`)); return; }
  if (LINK_ERROR) { loginView(note('warn', /expired|invalid/i.test(LINK_ERROR) ? 'El enlace expiró o ya se usó. Solicita uno nuevo con "¿Olvidaste tu contraseña?".' : LINK_ERROR)); return; }
  const client = sb();
  if (IS_RECOVERY || IS_INVITE) {
    render(card, shell(html`<p class="lead">Validando el enlace…</p>`));
    let done = false;
    client.auth.onAuthStateChange((event, session) => { if (!done && (event === 'PASSWORD_RECOVERY' || (IS_INVITE && session))) { done = true; resetView(IS_INVITE); } });
    const { data } = await client.auth.getSession();
    if (data.session && !done) { done = true; resetView(IS_INVITE); }
    setTimeout(() => { if (!done) loginView(note('warn', 'No se pudo validar el enlace. Solicita uno nuevo.')); }, 6000);
    return;
  }
  const { data } = await client.auth.getSession();
  if (data.session) { location.replace('index.html'); return; }
  const r = REASONS[REASON];
  loginView(r ? note(r[0], r[1]) : '');
}
start().catch((e) => render(card, shell(html`<h1>No se pudo iniciar</h1>${note('bad', friendlyError(e))}`)));
