/**
 * SOFA · Arranque de la aplicación (index.html)
 * Login → Supabase Auth → perfil → organización → permisos → aplicación.
 */
import { prepareProgressForUpdate } from './utils/progress-guard.js';
import { APP_VERSION } from './version.js?v=5.30.0';
import { CONFIG } from './config.js';
import { sb, configProblem } from './supabase.js';
import { getSession, loadContext, pickMembership, rememberMembership, signOut, watchAuth, startInactivityTimer } from './auth.js';
import { resolve, parseHash, DEFAULT_ROUTE } from './router.js?v=5.30.0';
import { readNavFavorites, toggleNavFavorite } from './utils/nav-favorites.js';
import { recordNavVisit, topNavRoutes } from './utils/nav-frequency.js';
import { AGENDA_WORKSPACE_ENABLED } from './utils/agenda-navigation.js';
import { visibleNav, extraNav, ROLES, homeRoute, aplicarMenu, olvidarMenu } from './utils/permissions.js';
import { html, render, raw, $, $$, applySidebarBadges } from './utils/dom.js';
import { icon as routeIcon } from './utils/route-icons.js';
import { toast, friendlyError, errorView, emptyView } from './utils/ui.js';
import { startUsageHeartbeat } from './utils/usage-heartbeat.js';
import { initials } from './utils/formatters.js';
import { supportViewStart, supportViewEnd, supportViewActive, supportViewSessionState } from './services/admin.js';
import { viewAsState } from './utils/view-as-state.js';
import { setDiagContext, setDiagRoute, logDiag } from './utils/diag-log.js';
import { initCommandPalette } from './modules/command-palette.js';

const app = document.getElementById('app');

/** 2.1 · Tema claro / oscuro / del sistema (preferencia de este navegador; variables en css/variables.css) */
let appearanceUserId = null;
const preferenceKey = (key) => appearanceUserId ? `${key}.${appearanceUserId}` : key;
const THEME_KEY = 'sofa.tema';
const THEMES = { sistema: 'Del sistema', light: 'Claro', dark: 'Oscuro' };
const getTheme = () => { try { const value = localStorage.getItem(preferenceKey(THEME_KEY)) || localStorage.getItem(THEME_KEY); return Object.hasOwn(THEMES, value) ? value : 'sistema'; } catch (_) { return 'sistema'; } };
function applyTheme(t) {
  if (t === 'light' || t === 'dark') document.documentElement.dataset.theme = t; else delete document.documentElement.dataset.theme;
  try { localStorage.setItem(preferenceKey(THEME_KEY), t); } catch (_) { /* sin almacenamiento */ }
}
applyTheme(getTheme());

/** 2.1b · Paleta del sidebar (preferencia por usuario/navegador; variables --sb-bg en css/variables.css) */
const PALETTE_KEY = 'sofa.paleta';
const PALETTES = { navy: 'Navy oscuro', sutil: 'Navy claro', medio: 'Bermuda medio', bermuda: 'Bermuda claro' };
const getPalette = () => { try { const v = localStorage.getItem(preferenceKey(PALETTE_KEY)) || localStorage.getItem(PALETTE_KEY); return Object.hasOwn(PALETTES, v) ? v : 'navy'; } catch (_) { return 'navy'; } };
function applyPalette(p) {
  if (p && p !== 'navy') document.documentElement.dataset.palette = p; else delete document.documentElement.dataset.palette;
  try { localStorage.setItem(preferenceKey(PALETTE_KEY), p); } catch (_) { /* sin almacenamiento */ }
}
applyPalette(getPalette());

/** 2.1 · Íconos de las familias del menú (SVG de línea, sin archivos externos) */
const ICON = (d) => `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${d}</svg>`;
const FAMILY_ICONS = {
  dia: ICON('<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"/>'),
  clientes: ICON('<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20c.8-3.5 3.4-5.5 6.5-5.5s5.7 2 6.5 5.5"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 14.8c1.6.8 2.6 2.6 3 5.2"/>'),
  facturacion: ICON('<path d="M6 2h9l4 4v16H6z"/><path d="M14 2v5h5M9 12h7M9 16h7"/>'),
  cobros: ICON('<rect x="2.5" y="5.5" width="19" height="13" rx="2"/><circle cx="12" cy="12" r="2.5"/><path d="M6 9v.01M18 15v.01"/>'),
  consultorio: ICON('<path d="M3 21V9l9-6 9 6v12"/><path d="M12 10v6M9 13h6"/>'),
  resultados: ICON('<path d="M3 21h18"/><rect x="5" y="11" width="3" height="7"/><rect x="10.5" y="7" width="3" height="11"/><rect x="16" y="3.5" width="3" height="14.5"/>'),
  admin: ICON('<circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z"/>'),
  cuenta: ICON('<circle cx="12" cy="8" r="4"/><path d="M4 21c1-4 4.2-6 8-6s7 2 8 6"/>'),
  contratos: ICON('<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 8h8M8 12h8M8 16h4"/>'),
  marketing: ICON('<path d="M3 10v4h4l11 5V5L7 10zM7 14l2 7"/>'),
  favoritos: ICON('<path d="M12 3l2.8 5.7 6.2.9-4.5 4.4 1.1 6.2L12 17.3l-5.6 2.9 1.1-6.2L3 9.6l6.2-.9z"/>'),
  mas: ICON('<circle cx="5" cy="12" r="1.5"/><circle cx="12" cy="12" r="1.5"/><circle cx="19" cy="12" r="1.5"/>'),
  // 31/10/2026 · Las familias propias de Médico, Secretaria, Facturación, Cobros, Comercial y
  // Operaciones (FAMILIAS_ROL, 30/10/2026) usaban claves que no estaban aquí, así que CADA grupo
  // de su menú caía al ícono genérico de «Más» (•••) — el médico veía el mismo ícono repetido en
  // "Mi día", "Mis pacientes", "Mi trabajo", "Mi dinero" y "Mi consultorio". Un ícono por clave.
  pacientes: ICON('<circle cx="9" cy="7" r="3"/><path d="M3.3 20c.7-3.3 3-5 5.7-5s5 1.7 5.7 5"/><path d="M18 9v4M16 11h4"/>'),
  trabajo: ICON('<rect x="5" y="3" width="14" height="18" rx="2"/><path d="M9 3v2h6V3"/><path d="M8 11l2 2 4-4M8 16l2 2 4-4"/>'),
  dinero: ICON('<circle cx="12" cy="12" r="9"/><path d="M12 7v10"/><path d="M9.3 9.6c0-1.4 1.3-2.4 2.7-2.3 1.4.1 2.3 1 2.3 2 0 1.2-1.1 1.8-2.6 2.1-1.6.3-2.7 1-2.7 2.3 0 1.1 1 2 2.4 2 1.6 0 2.8-.9 2.9-2.2"/>'),
  glosas: ICON('<path d="M6 2h9l4 4v16H6z"/><path d="M14 2v5h5"/><path d="M12 11v4M12 17v.01"/>'),
  cartera: ICON('<rect x="3" y="7" width="18" height="13" rx="2"/><path d="M8 7V5a2 2 0 0 1 2-2h4a2 2 0 0 1 2 2v2"/><path d="M3 12h18"/>'),
  crecimiento: ICON('<path d="M3 17l6-6 4 4 7-8"/><path d="M15 6h5v5"/>'),
  habilitacion: ICON('<path d="M12 2l8 3v6c0 5-3.5 8.5-8 11-4.5-2.5-8-6-8-11V5z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>'),
  radicacion: ICON('<path d="M3 11l18-8-8 18-2.5-7.5z"/><path d="M11.5 13.5L21 3"/>'),
  consulta: ICON('<path d="M6 3v6a4 4 0 0 0 8 0V3"/><path d="M6 3H4M14 3h2"/><circle cx="18" cy="15.5" r="2.5"/><path d="M14 9v3a4 4 0 0 0 1.9 3.4"/>')
};
const state = { session: null, profile: null, memberships: [], membership: null, role: null, operatorId: null, viewAs: null };

/**
 * 2.? · "Ver como" (modo soporte, solo lectura): el Super Admin ve las pantallas
 * de un cliente tal como las ve el médico, para dar seguimiento o resolver dudas.
 * No cambia de sesión ni de usuario: sigue siendo el Super Admin ante Supabase
 * (por eso puede ver los datos del cliente, que ya le están permitidos por RLS);
 * solo cambia qué menú y pantallas renderiza esta pestaña. Para que "solo lectura"
 * sea real en la interfaz, un candado global bloquea cualquier guardar mientras
 * el modo está activo. Queda una auditoría SOLO interna de SOFA (nadie del
 * cliente la ve): cuándo, quién y en cuál organización.
 */
const VIEW_AS_ROLE_NAME = { client: 'Médico', capturer: 'Secretaria / Capturista', asistente: 'Asistente de consulta' };
/**
 * @param org {id, legal_name}
 * @param target opcional: {userId, role, name} para "ver como" una secretaria en concreto.
 *   Sin target, "ver como" el médico/consultorio en general (como antes).
 *
 * P3.B (2026-12-09) · Si target está presente, pide motivo (≥30 chars), crea la sesión
 * pendiente, muestra un diálogo de espera, y recién entra en modo soporte cuando la persona
 * objetivo aprueba desde su propia cuenta. Sin consentimiento no se cambia la UI.
 */
export async function enterViewAs(org, target = null) {
  if (state.role !== 'super_admin') return;
  const role = target?.role || 'client';
  let sessionId = null;

  if (target?.userId) {
    const { formDialog } = await import('./utils/ui.js');
    const reason = await formDialog({
      title: `Pedir acceso para ver como ${target.name || 'esta persona'}`,
      body: html`<p>${target.name || 'La persona objetivo'} recibirá una notificación y debe aprobar la solicitud antes de que puedas entrar en modo soporte.</p>
        <div class="field"><label for="svr">Motivo (mínimo 30 caracteres)</label>
          <textarea id="svr" name="reason" rows="3" required minlength="30" placeholder="Qué vas a revisar y para qué"></textarea></div>`,
      submitLabel: 'Enviar solicitud',
      onSubmit: async (data) => {
        const r = (data.reason || '').trim();
        if (r.length < 30) throw Object.assign(new Error('El motivo debe tener al menos 30 caracteres.'), { code: '22023' });
        return r;
      }
    });
    if (!reason) return;
    try { sessionId = await supportViewStart(org.id, target.userId, reason); }
    catch (e) { toast(friendlyError(e), 'bad'); return; }
    const approved = await waitForTargetApproval(sessionId, target.name || 'la persona objetivo');
    if (!approved) return;
  } else {
    try { sessionId = await supportViewStart(org.id, null); }
    catch (e) { toast(friendlyError(e), 'bad'); return; }
  }

  state.real = { role: state.role, membership: state.membership };
  state.role = role;
  state.membership = { organization_id: org.id, organization: org.legal_name, kind: 'client', role, role_name: VIEW_AS_ROLE_NAME[role] || role };
  state.viewAs = { sessionId, orgId: org.id, orgName: org.legal_name, targetName: target?.name || null, role };
  viewAsState.active = true;
  document.documentElement.dataset.supportView = '1';   // 5.31.0 · activa el difuminado de PII vía CSS
  layout();
  history.replaceState(null, '', `#/${homeRoute(role, AGENDA_WORKSPACE_ENABLED)}`);
  route();
}

/** P3.B · Diálogo bloqueante mientras se espera que la persona objetivo apruebe o rechace.
 *  Pollea cada 5 s. Devuelve true si fue aprobada, false si fue rechazada / vencida / cancelada.
 *  Si el actor cancela aquí, cierra la sesión pendiente para que no quede abierta. */
async function waitForTargetApproval(sessionId, targetName) {
  const d = document.createElement('dialog');
  d.className = 'dlg';
  render(d, html`<div class="dh">Esperando aprobación</div>
    <div class="db"><p>Se envió la solicitud a ${targetName}. Esta pantalla continúa cuando apruebe desde su cuenta.</p>
      <p class="muted" id="svwait-status"><span class="spinner" aria-hidden="true"></span> Pendiente…</p></div>
    <div class="df"><button class="btn" data-cancel>Cancelar</button></div>`);
  document.body.appendChild(d);
  d.showModal();
  let cancelled = false;
  d.querySelector('[data-cancel]').addEventListener('click', () => { cancelled = true; d.close('cancel'); });
  try {
    while (!cancelled) {
      await new Promise((r) => setTimeout(r, 5000));
      if (cancelled) break;
      let st;
      try { st = await supportViewSessionState(sessionId); }
      catch (_) { continue; } // transitorio
      if (st.state === 'approved') { d.close('ok'); return true; }
      if (st.state === 'denied') {
        toast(`${targetName} rechazó la solicitud${st.denied_reason ? `: ${st.denied_reason}` : '.'}`, 'bad');
        d.close('denied'); return false;
      }
      if (st.state === 'expired' || st.state === 'closed' || st.state === 'missing') {
        toast('La solicitud ya no está disponible.', 'warn');
        d.close('expired'); return false;
      }
    }
    // cancel branch: cierra la sesión pendiente del lado servidor
    try { await supportViewEnd(sessionId); } catch (_) { /* vencerá sola */ }
    return false;
  } finally { if (d.isConnected) d.remove(); }
}
async function exitViewAs() {
  if (!state.viewAs) return;
  const { sessionId } = state.viewAs;
  state.role = state.real.role; state.membership = state.real.membership; state.real = null; state.viewAs = null;
  viewAsState.active = false;
  delete document.documentElement.dataset.supportView;   // 5.31.0 · desactiva el difuminado de PII
  supportViewEnd(sessionId).catch(() => { /* la sesión se cierra sola por antigüedad si esto falla */ });
  layout();
  history.replaceState(null, '', `#/${homeRoute(state.role, AGENDA_WORKSPACE_ENABLED)}`);
  route();
}
/** Candado global de solo lectura mientras "Ver como" está activo: bloquea todo guardar sin tener que tocar cada pantalla. */
function blockIfViewAs(e) {
  if (!state.viewAs) return;
  e.preventDefault(); e.stopImmediatePropagation();
  toast('Modo solo lectura: estás viendo como el cliente. No se puede guardar.', 'warn');
}
document.addEventListener('submit', blockIfViewAs, true);
document.addEventListener('click', (e) => { if (state.viewAs && e.target.closest('[data-act]')) blockIfViewAs(e); }, true);
// También bloquea imprimir/exportar PDF (window.print se usa en toda la app: historia clínica, reportes, recetas…)
const realPrint = window.print.bind(window);
window.print = function (...args) {
  if (state.viewAs) { toast('Modo solo lectura: no se puede imprimir ni exportar mientras ves como el cliente.', 'warn'); return undefined; }
  return realPrint(...args);
};

function fatal(title, text, actions = '') {
  render(app, html`<div class="auth-wrap"><div class="auth-card" role="alert">
    <div class="logo"><img class="logo-full" src="assets/brand/sofa-logo.png" alt="SOFA · Soluciones de Facturación Médica" width="992" height="321"></div>
    <h1>${title}</h1><p class="lead">${text}</p>${actions}</div></div>`);
}

/**
 * 1.9 · Primer acceso: si el usuario entró con la clave temporal (creada con «Crear usuario»),
 * debe cambiarla antes de usar el sistema. Si falla su verificación, se detiene el arranque hasta poder comprobarla.
 */
async function passwordGate() {
  try {
    const cc = await import('./modules/cambio-clave.js');
    if (!(await cc.needsPasswordChange())) return false;
    render(app, html`<div class="auth-wrap"><div class="auth-card" id="cambioClave"></div></div>`);
    await cc.render($('#cambioClave'), { onDone: () => setTimeout(() => location.reload(), 800) });
    return true;
  } catch (e) {
    fatal('No se pudo verificar la seguridad de la cuenta', 'Comprueba la conexión y vuelve a intentarlo. Debemos verificar si necesitas cambiar la contraseña antes de abrir el sistema.', html`<button class="btn primary" id="retryPasswordGate">Reintentar</button>`);
    $('#retryPasswordGate').onclick = () => location.reload();
    return true;
  }
}

async function boot() {
  const problem = configProblem();
  if (problem) { fatal('Configuración pendiente', problem, html`<p class="small muted">Edita <b>js/config.js</b> en el repositorio con la Project URL y la Publishable key (paso 7 de la Iteración 2).</p>`); return; }

  try { state.session = await getSession(); }
  catch (e) { fatal('No se pudo iniciar', friendlyError(e), html`<button class="btn primary" id="rt">Reintentar</button>`); $('#rt').onclick = () => location.reload(); return; }
  if (!state.session) { location.replace('login.html'); return; }
  // 4.7.0 · Dos pasos al entrar (falla cerrado): con factor verificado se pide el código antes de cargar nada
  try { const mfa = await import('./modules/entrada-mfa.js'); if (await mfa.pedirCodigo(app, { onSalir: () => signOut('salida') })) return; }
  catch (e) { fatal('No se pudo comprobar la verificación en dos pasos', 'Por seguridad no se abre el sistema. Recargue la página; si sigue igual, avise al Administrador.', html`<button class="btn primary" id="rt">Reintentar</button> <button class="btn" id="out">Cerrar sesión</button>`); $('#rt').onclick = () => location.reload(); $('#out').onclick = () => signOut('salida'); return; }

  let ctx;
  try { ctx = await loadContext(); }
  catch (e) {
    if (/expired|jwt/i.test(String(e?.message)) || e?.code === 'PGRST301') { signOut('sesion'); return; }
    fatal('No se pudo cargar tu perfil', friendlyError(e), html`<button class="btn primary" id="rt">Reintentar</button> <button class="btn" id="out">Cerrar sesión</button>`);
    $('#rt').onclick = () => location.reload(); $('#out').onclick = () => signOut('salida'); return;
  }
  if (!ctx || ctx.is_active === false) {
    fatal('Usuario desactivado', 'Tu usuario está desactivado. Si crees que es un error, contacta al administrador de SOFA.', html`<button class="btn primary" id="out">Cerrar sesión</button>`);
    $('#out').onclick = () => signOut('sin-acceso'); return;
  }
  state.profile = ctx; state.memberships = ctx.memberships || [];
  state.membership = pickMembership(ctx);
  if (!state.membership) {
    fatal('Aún no tienes un rol asignado', `Tu usuario (${state.session.user.email}) existe, pero todavía no tiene organización ni rol. Pide al Super Admin que te lo asigne.`, html`<button class="btn primary" id="out">Cerrar sesión</button>`);
    $('#out').onclick = () => signOut('sin-acceso'); return;
  }
  state.role = state.membership.role;
  // 31/10/2026 · Registro de diagnóstico (solo lo lee el Súper Admin): queda aquí, justo tras
  // resolver el rol, el "aal" real de la sesión (aal1/aal2) — es el dato que hacía falta para
  // saber si "el Súper Admin no ve los clientes" es MFA sin completar o algo más.
  try {
    const { data: aalData } = await sb().auth.mfa.getAuthenticatorAssuranceLevel();
    setDiagContext({ userId: state.session.user.id, email: state.session.user.email, role: state.role, orgId: state.membership.organization_id, aal: aalData?.currentLevel || null });
    logDiag('info', null, 'Inicio de sesión', { memberships: state.memberships.length, nextLevel: aalData?.nextLevel || null });
  } catch (_) { /* el registro de diagnóstico nunca debe bloquear el arranque */ }
  // 4.7.0 · Si SOFA exige dos pasos al personal y esta cuenta no tiene factor, se guía a inscribirlo (falla cerrado)
  try { const mfa = await import('./modules/entrada-mfa.js'); if (await mfa.exigirInscripcion(app, state.role, { onSalir: () => signOut('salida') })) return; }
  catch (e) { fatal('No se pudo comprobar la política de seguridad', 'Por seguridad no se abre el sistema. Recargue la página; si sigue igual, avise al Administrador.', html`<button class="btn primary" id="rt">Reintentar</button> <button class="btn" id="out">Cerrar sesión</button>`); $('#rt').onclick = () => location.reload(); $('#out').onclick = () => signOut('salida'); return; }
  if (await passwordGate()) return;   // 1.9 · cambio de clave obligatorio en el primer acceso
  // 2026-12-09 · P3.B · Antes de pintar nada, si alguien de SOFA pidió "ver como"
  // esta cuenta, muestra el diálogo bloqueante para que la persona apruebe o rechace.
  // Hasta que no conteste, la sesión queda pendiente y `app.view_as_user()` no la activa.
  try {
    const { showPendingSupportViewRequests } = await import('./modules/soporte-acceso.js');
    await showPendingSupportViewRequests();
  } catch (_) { /* si falla la comprobación de pendientes, no bloquea el arranque */ }
  // Organización operadora (SOFA) para crear registros del CRM; null para usuarios de clientes
  state.operatorId = (state.memberships.find((m) => m.kind === 'operator') || {}).organization_id || null;
  // 31/10/2026 · Si quedó una sesión de "Ver como" sin cerrar (pestaña cerrada sin pulsar «Salir»),
  // esto la detecta al entrar de nuevo —en cualquier dispositivo— y muestra el aviso con «Salir»,
  // en vez de dejar a la cuenta viendo un solo consultorio sin ninguna explicación en pantalla.
  if (state.role === 'super_admin') {
    try {
      const av = await supportViewActive();
      if (av) {
        state.real = { role: state.role, membership: state.membership };
        state.role = av.role_code;
        state.membership = { organization_id: av.org_id, organization: av.org_name, kind: 'client', role: av.role_code, role_name: VIEW_AS_ROLE_NAME[av.role_code] || av.role_code };
        state.viewAs = { sessionId: av.session_id, orgId: av.org_id, orgName: av.org_name, targetName: av.target_name || null, role: av.role_code };
        viewAsState.active = true;
        document.documentElement.dataset.supportView = '1';   // 5.31.0 · restaura el difuminado de PII si la sesión seguía abierta
      }
    } catch (_) { /* si no se pudo comprobar, se sigue con el rol normal: nunca bloquea el arranque */ }
  }
  appearanceUserId = state.session.user.id;
  applyTheme(getTheme());
  applyPalette(getPalette());
  await menuConfigurado();
  layout();
  watchAuth();
  startInactivityTimer();
  startUsageHeartbeat();
  window.addEventListener('hashchange', route);
  if (!location.hash || (location.hash.replace(/^#\/?/, '') === DEFAULT_ROUTE && homeRoute(state.role, AGENDA_WORKSPACE_ENABLED) !== DEFAULT_ROUTE)) history.replaceState(null, '', `#/${homeRoute(state.role, AGENDA_WORKSPACE_ENABLED)}`);
  route();
  registerSW();

  // 5.72.0 · Nudge sutil tras 2 entradas sin confiar en este equipo. Diferido: no
  //  bloquea el arranque, no muestra UI si no procede (counter < 2, usuario ya
  //  descartó, ya hay trusted token, o sesión no aal2). Se auto-desmonta al
  //  elegir o descartar; el usuario puede ignorarlo y seguir usando SOFA.
  try {
    const [{ maybeShowTrustedNudge }, aalRes] = await Promise.all([
      import('./utils/trusted-nudge.js'),
      sb().auth.mfa.getAuthenticatorAssuranceLevel(),
    ]);
    maybeShowTrustedNudge({ currentAal: aalRes?.data?.currentLevel || null });
  } catch (_) { /* el nudge es un extra: si falla, silencio */ }
}

/** 5.17.0 · I73 · Trae el menú que el Super Admin dejó configurado en «Permisos y menús».
 *  Si no se puede —sin red, sin permiso, la tabla vacía, la migración sin aplicar— no pasa nada:
 *  se usan los valores del código, que son los de siempre. Nunca deja a nadie sin menú, y por eso
 *  esto no bloquea el arranque ni muestra error: el menú de fábrica es una respuesta correcta. */
async function menuConfigurado() {
  try {
    const c = sb();
    if (!c) { olvidarMenu(); return; }
    const { data, error } = await c.rpc('role_menu_get');
    if (error || !data) { olvidarMenu(); return; }
    aplicarMenu(data.config);
  } catch (_) { olvidarMenu(); }
}

function layout() {
  const name = state.profile.full_name || state.session.user.email;
  const multi = state.memberships.length > 1;
  render(app, html`
  <a class="skip" href="#main">Saltar al contenido</a>
  <div class="app" data-menu="${getMenuLayout()}">
    <aside class="sidebar" id="sidebar" aria-label="Menú principal">
      <div class="mobile-menu-heading"><strong>Menú</strong><button id="closeSidebar" type="button" aria-label="Cerrar menú">×</button></div>
      <div class="brand"><img class="logo-full" src="assets/brand/sofa-logo-white.png" alt="SOFA · Soluciones de Facturación Médica" width="942" height="321"></div>
      <div class="ws-context" id="wsContext">
        <div class="ws-org">${state.membership.organization}</div>
        <div class="ws-role"><span class="ws-role-badge">${ROLES[state.role]?.name || state.role}</span></div>
        ${multi ? html`<button class="ws-switch" id="wsSwitch" aria-label="Cambiar organización" title="Cambiar organización">${raw('<svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M16 3h5v5M4 20L21 3M21 16v5h-5M15 15l6 6M4 4l5 5"/></svg>')} Cambiar</button>` : ''}
      </div>
      <div class="nav-search"><label class="sr-only" for="navSearch">Buscar en el menú</label><input id="navSearch" type="search" placeholder="Buscar módulo…" autocomplete="off"></div>
      <div id="navResultCount" role="status" aria-atomic="true" class="sr-only"></div>
      <div id="navFavorites" class="nav nav-favorites" aria-label="Módulos favoritos"></div>
      <div id="navFrequent" class="nav nav-frequent" aria-label="Módulos frecuentes" hidden></div>
      <nav class="nav nav-v2" id="nav"></nav>
      <div class="activity-feed" id="activityFeed" aria-label="Actividad reciente"></div>
      <div class="side-foot">v${APP_VERSION}</div>
    </aside>
    <div class="scrim" id="scrim"></div>
    <div id="appContent" style="min-width:0;display:flex;flex-direction:column">
      <nav class="topnav" id="topnav" aria-label="Menú horizontal" hidden>
        <div class="topnav-groups" id="topnavGroups"></div>
        <div class="topnav-tabs" id="topnavTabs"></div>
      </nav>
      <header class="topbar">
        <button class="menu-btn" id="menuBtn" aria-label="Abrir menú" aria-controls="sidebar" aria-expanded="false">☰</button>
        <span class="topbar-crumb" id="topbarCrumb" aria-hidden="true"></span>
        <h1 id="pageTitle">SOFA</h1>
        ${state.viewAs ? html`<span class="org-chip" title="${state.membership.organization}">${state.membership.organization}</span>`
                : multi ? html`<label class="sr-only" for="orgSel">Organización activa</label><select class="org-select" id="orgSel">${state.memberships.map((m) => html`<option value="${m.organization_id}" ${m.organization_id === state.membership.organization_id ? raw('selected') : ''}>${m.organization} · ${m.role_name}</option>`)}</select>`
                : html`<span class="org-chip" title="${state.membership.organization}">${state.membership.organization}</span>`}
        <button class="user-btn" id="userBtn" aria-label="Menú de cuenta de ${name}" aria-haspopup="menu" aria-expanded="false"><span class="avatar" aria-hidden="true">${initials(name)}</span><span class="nm">${name}</span></button>
      </header>
      ${state.viewAs ? html`<div class="banner viewas" role="status">👁 Viendo como ${state.viewAs.targetName ? html`<b>${state.viewAs.targetName}</b> (${VIEW_AS_ROLE_NAME[state.viewAs.role] || state.viewAs.role} · ${state.viewAs.orgName})` : html`<b>${state.viewAs.orgName}</b>`} — modo soporte, solo lectura. <button type="button" class="btn sm" id="exitViewAs">Salir</button></div>` : ''}
      <div class="banner offline" id="offline" hidden role="status">Sin conexión. Los cambios no se guardarán hasta que vuelva internet.</div>
      <main class="page" id="main" tabindex="-1"></main>
    </div>
  </div>`);
  renderNav(); bindNav(); renderActivityFeed();
  cmdPalette = cmdPalette || initCommandPalette({ items: paletteItems, scopeKey: navScopeKey, currentRoute: () => parseHash().route });
  $('#navFavorites')?.addEventListener('click', (e) => changeNavFavorite(e.target.closest('[data-nav-favorite]')));
  $('#navFrequent')?.addEventListener('click', (e) => changeNavFavorite(e.target.closest('[data-nav-favorite]')));
  $('#topnavTabs')?.addEventListener('click', (e) => changeNavFavorite(e.target.closest('[data-nav-favorite]')));
  $('#topnavGroups')?.addEventListener('click', (e) => {
    const b = e.target.closest('button[data-fam]'); if (!b) return;
    horizFamilia = b.dataset.fam;
    renderTopNav();
  });
  $('#wsSwitch')?.addEventListener('click', () => {
    const sel = $('#orgSel'); if (sel) { sel.focus(); sel.showPicker?.(); }
    else { const wsEl = $('#wsContext'); wsEl?.classList.toggle('ws-expanded'); }
  });
  $('#menuBtn').onclick = () => toggleMenu(true);
  $('#closeSidebar').onclick = () => toggleMenu(false);
  $('#scrim').onclick = () => toggleMenu(false);
  document.addEventListener('keydown', (e) => { if (e.key === 'Escape') { toggleMenu(false); closeUserMenu(); } });
  $('#userBtn').onclick = (e) => { e.stopPropagation(); openUserMenu(); };
  $('#orgSel')?.addEventListener('change', async (e) => {
    try{await prepareProgressForUpdate();rememberMembership(e.target.value);location.reload();}
    catch(error){e.target.value=state.membership.organization_id;toast(error.message,'bad');}
  });
  $('#exitViewAs')?.addEventListener('click', () => exitViewAs());
  const net = () => { $('#offline').hidden = navigator.onLine; };
  window.addEventListener('online', net); window.addEventListener('offline', net); net();
}

/** CX Hub · Actividad reciente — muestra las últimas 3 pantallas visitadas como accesos rápidos
 *  en el sidebar, entre la navegación principal y el pie. Se lee de sessionStorage para no
 *  persistir datos sensibles, y se actualiza en cada cambio de ruta. */
const ACTIVITY_MAX = 3;
const ACTIVITY_KEY = 'sofa.recent';
function pushRecentRoute(route, label) {
  if (!route || route === 'inicio') return;
  try {
    const list = JSON.parse(sessionStorage.getItem(ACTIVITY_KEY) || '[]');
    const filtered = list.filter((r) => r.route !== route);
    filtered.unshift({ route, label, ts: Date.now() });
    sessionStorage.setItem(ACTIVITY_KEY, JSON.stringify(filtered.slice(0, 8)));
  } catch { /* sessionStorage no disponible */ }
}
function renderActivityFeed() {
  const el = $('#activityFeed'); if (!el) return;
  try {
    const list = JSON.parse(sessionStorage.getItem(ACTIVITY_KEY) || '[]').slice(0, ACTIVITY_MAX);
    if (!list.length) { render(el, html`<div class="af-empty">Tus últimas pantallas aparecerán aquí.</div>`); return; }
    render(el, html`<div class="af-title">Recientes</div>${list.map((r) =>
      html`<a class="af-item" href="#/${r.route}"><span class="af-dot"></span><span class="af-label">${r.label}</span><span class="af-time">${recentTimeAgo(r.ts)}</span></a>`
    )}`);
  } catch { /* sessionStorage no disponible */ }
}
function recentTimeAgo(ts) {
  const diff = Math.floor((Date.now() - ts) / 60000);
  if (diff < 1) return 'ahora';
  if (diff < 60) return `${diff}m`;
  const h = Math.floor(diff / 60);
  return h < 24 ? `${h}h` : '';
}

/** 29/10/2026 · Menú horizontal, alternativa al lateral (conviven: el usuario elige cuál ver,
 *  igual que el tema claro/oscuro). Solo tiene sentido con ancho de escritorio — en pantallas
 *  angostas siempre se usa el lateral como cajón, sea cual sea la preferencia (ver CSS). */
const MENU_LAYOUT_KEY = 'sofa.menu.layout';
const MENU_LAYOUT_NAME = { lateral: 'En cascada', horizontal: 'Horizontal' };
const getMenuLayout = () => { try { return (localStorage.getItem(preferenceKey(MENU_LAYOUT_KEY)) || localStorage.getItem(MENU_LAYOUT_KEY)) === 'horizontal' ? 'horizontal' : 'lateral'; } catch (_) { return 'lateral'; } };
function setMenuLayout(v) { try { localStorage.setItem(preferenceKey(MENU_LAYOUT_KEY), v); } catch (_) { /* sin almacenamiento: no se recuerda */ } }
/** Familia elegida a mano en el menú horizontal (para previsualizar sus pantallas antes de
 *  entrar a alguna); se olvida en cada navegación real, momento en que vuelve a seguir la ruta activa. */
let horizFamilia = null;

/** 2.0 · Grupos plegables (se recuerdan en este navegador) y búsqueda en el menú. */
const NAV_KEY = 'sofa.nav.cerrados';
/** 2.? · Si el menú de un rol tiene pocos módulos en total, los acordeones por familia solo estorban:
 * se muestra como lista plana, sin encabezados de grupo que haya que abrir para ver 2 o 3 enlaces. */
const FLAT_NAV_THRESHOLD = 14;
const closedGroups = () => { try { return new Set(JSON.parse(localStorage.getItem(navScopeKey(NAV_KEY)) || '[]')); } catch (_) { return new Set(); } };
const saveClosed = (set) => { try { localStorage.setItem(navScopeKey(NAV_KEY), JSON.stringify([...set])); } catch (_) { /* sin almacenamiento: no se recuerda */ } };
const norm = (t) => String(t || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
let navMapOpen = false;
let navContext = '';
const navScope = () => ({ userId: state.session?.user?.id, organizationId: state.membership?.organization_id, role: state.role });
const navScopeKey = (key) => `${key}.${[state.session?.user?.id || '', state.membership?.organization_id || '', state.role || '', state.viewAs ? 'support' : 'normal'].map(encodeURIComponent).join('.')}`;
const allowedNavItems = () => [...visibleNav(state.role, AGENDA_WORKSPACE_ENABLED).flatMap((g) => g.items), ...extraNav(state.role)];
/** 5.42 · Paleta de comandos: rutas que el rol puede abrir, con su familia, para el salto rápido (Ctrl/⌘+K). */
let cmdPalette = null;
const paletteItems = () => {
  const groups = visibleNav(state.role, AGENDA_WORKSPACE_ENABLED);
  const inGroups = groups.flatMap((g) => g.items.map((i) => ({ route: i.route, label: i.label, group: g.group })));
  const seen = new Set(inGroups.map((i) => i.route));
  const extra = extraNav(state.role).filter((i) => !seen.has(i.route)).map((i) => ({ route: i.route, label: i.label, group: 'Otros módulos' }));
  return [...inGroups, ...extra];
};
function favoriteItems() {
  const allowed = allowedNavItems();
  const saved = readNavFavorites(navScope(), allowed.map((i) => i.route));
  return saved.map((r) => allowed.find((i) => i.route === r)).filter(Boolean);
}
function favoriteButton(i) {
  const pinned = favoriteItems().some((x) => x.route === i.route);
  return html`<button type="button" class="nav-star" data-nav-favorite="${i.route}" aria-pressed="${String(pinned)}" aria-label="${pinned ? 'Quitar de' : 'Agregar a'} favoritos: ${i.label}" ${state.viewAs ? raw('disabled title="Modo soporte: solo lectura"') : ''}>${pinned ? '★' : '☆'}</button>`;
}
function changeNavFavorite(button) {
  const origin = button?.closest('#topnavTabs') ? '#topnavTabs' : button?.closest('#navFavorites') ? '#navFavorites' : '#nav';
  if (state.viewAs || !button) return;
  try {
    toggleNavFavorite(navScope(), button.dataset.navFavorite, allowedNavItems().map((i) => i.route));
    renderNav();
    const matches = $$('[data-nav-favorite]').filter((b) => b.dataset.navFavorite === button.dataset.navFavorite);
    (matches.find((b) => b.closest(origin) && b.getClientRects().length) || matches.find((b) => b.getClientRects().length))?.focus();
  } catch (e) { toast(e.message, 'bad'); }
}
function renderFavorites() {
  const items = favoriteItems(); const { route } = parseHash();
  render($('#navFavorites'), html`<div class="nav-favorites-title">★ Favoritos</div>${items.length ? items.map((i) => html`<div class="nav-link-row"><a href="#/${i.route}" ${i.route === route ? raw('aria-current="page"') : ''}>${raw(routeIcon(i.route))}<span class="nav-ic-lbl">${i.label}</span></a>${favoriteButton(i)}</div>`) : html`<p class="nav-favorites-empty">Marca ☆ junto a un módulo para tenerlo a mano.</p>`}`);
}
/** «Frecuentes»: los módulos que este usuario abre más seguido, para tenerlos a mano sin buscarlos.
 *  Deja fuera los que ya están en Favoritos y la ruta activa; solo rutas que el rol puede abrir.
 *  Se nutre de recordNavVisit() en cada navegación real (ver route()). */
function renderFrequent() {
  const host = $('#navFrequent'); if (!host) return;
  const allowed = allowedNavItems();
  const pinned = favoriteItems().map((i) => i.route);
  const { route } = parseHash();
  const top = topNavRoutes(navScope(), allowed.map((i) => i.route), { exclude: [...pinned, route], limit: 6 });
  const items = top.map((r) => allowed.find((i) => i.route === r)).filter(Boolean);
  if (!items.length) { host.hidden = true; render(host, html``); return; }
  host.hidden = false;
  render(host, html`<div class="nav-favorites-title">🕑 Frecuentes</div>${items.map((i) => html`<div class="nav-link-row"><a href="#/${i.route}" ${i.route === route ? raw('aria-current="page"') : ''}>${raw(routeIcon(i.route))}<span class="nav-ic-lbl">${i.label}</span></a>${favoriteButton(i)}</div>`)}`);
}
function navigationGroupsWithFavorites() {
  const items = favoriteItems();
  return [...(items.length ? [{ key: 'favoritos', group: 'Favoritos', items }] : []), ...visibleNav(state.role, AGENDA_WORKSPACE_ENABLED)];
}
function renderNav() {
  const context = navScopeKey('context');
  if (navContext !== context) { navMapOpen = false; navContext = context; }
  renderFavorites(); renderFrequent(); renderTopNav();
  const nav = $('#nav'); if (!nav) return;
  const { route } = parseHash();
  const q = norm($('#navSearch')?.value).trim();
  const closed = closedGroups();
  const resultCount = $('#navResultCount');
  if (resultCount) resultCount.textContent = '';
  $('#sidebar')?.classList.toggle('nav-browsing', !!q || navMapOpen);
  const link = (i) => html`<div class="nav-link-row"><a href="#/${i.route}" ${i.route === route ? raw('aria-current="page"') : ''}>${raw(routeIcon(i.route))}<span class="nav-ic-lbl">${i.label}</span>${i.ready ? '' : html`<span class="soon" title="Llega en la Iteración ${i.iteration}">It. ${i.iteration}</span>`}</a>${favoriteButton(i)}</div>`;
  const groups = visibleNav(state.role, AGENDA_WORKSPACE_ENABLED);
  // 5.11.0 · la pista solo vale la pena cuando hay bastante fuera del menú. Con 2 o 4 módulos
  // (Prospecto, Facturación, Secretaria) sería ruido para quien menos navega el sistema.
  const nExtra = extraNav(state.role).length;
  const mostrarPista = nExtra >= 10;
  const mapControl = html`<button type="button" id="navMapToggle" class="nav-map-toggle" aria-pressed="${String(navMapOpen)}">${navMapOpen ? 'Volver al menú habitual' : 'Ver todos mis módulos'}${navMapOpen ? '' : html`<span class="mobile-module-count"> (${allowedNavItems().length})</span>`}</button>`;
  if (navMapOpen && !q) {
    const items = allowedNavItems();
    render(nav, html`${mapControl}<p class="nav-hint">${items.length} módulos disponibles para tu rol. Este catálogo incluye los accesos adicionales.</p><div class="nav-hits">${items.map(link)}</div>`);
    applySidebarBadges(); return;
  }
  if (q) {
    const hits = groups.flatMap((g) => g.items.filter((i) => norm(i.label).includes(q) || norm(g.group).includes(q)));
    // 5.11.0 · el buscador también encuentra lo que el rol puede abrir aunque no esté en su menú.
    const otros = extraNav(state.role).filter((i) => norm(i.label).includes(q));
    const count = hits.length + otros.length;
    if (resultCount) resultCount.textContent = count === 1 ? '1 resultado' : `${count} resultados`;
    render(nav, html`${mapControl}${(hits.length || otros.length)
      ? html`${hits.length ? html`<div class="nav-hits">${hits.map(link)}</div>` : ''}
             ${otros.length ? html`<div class="nav-otros"><p class="nav-otros-t">Otros módulos a los que tienes acceso</p><div class="nav-hits">${otros.map(link)}</div></div>` : ''}`
      : html`<p class="nav-empty">No hay ningún módulo con «${$('#navSearch').value}» al que tengas acceso. Borra la búsqueda para ver tu menú.</p>`}`);
    applySidebarBadges(); return;
  }
  const total = groups.reduce((n, g) => n + g.items.length, 0);
  if (total <= FLAT_NAV_THRESHOLD && state.role !== 'client') {
    render(nav, html`${mapControl}<div class="nav-items nav-flat">${groups.flatMap((g) => g.items).map(link)}</div>`);
    applySidebarBadges(); return;
  }
  // 28/10/2026: con muchos grupos, abrirlos uno por uno (o cerrarlos uno por uno) para buscar
  // algo se vuelve lento. Un botón arriba abre o cierra todos de una vez; el grupo de la ruta
  // activa igual se queda abierto, como ya pasa con el estado guardado por grupo.
  const anyClosed = groups.some((g) => closed.has(g.group) && !g.items.some((i) => i.route === route));
  render(nav, html`${mapControl}<div class="nav-browse-heading"><strong>Explorar por área</strong>${groups.length > 1 ? html`<button type="button" class="nav-toggle-all" id="navToggleAll">${anyClosed ? 'Abrir todo' : 'Cerrar todo'}</button>` : ''}</div>
  ${groups.map((g, index) => {
    const active = g.items.some((i) => i.route === route);
    const open = active || !closed.has(g.group);
    return html`<div class="nav-group ${open ? 'open' : ''}">
      <button type="button" class="nav-group-btn fam-${g.key || 'mas'}" data-group="${g.group}" aria-controls="navArea${index}" aria-expanded="${open ? 'true' : 'false'}"><span class="nav-ico">${raw(FAMILY_ICONS[g.key] || FAMILY_ICONS.mas)}</span><span class="nav-gname">${g.group}</span><span class="nav-count">${g.items.length}</span></button>
      <div class="nav-items" id="navArea${index}" ${open ? '' : raw('hidden')}>${g.items.map(link)}</div></div>`;
  })}
  ${mostrarPista ? html`<p class="nav-hint">Tu menú muestra lo que usas a diario. Busca arriba para abrir otros ${nExtra} módulos a los que tienes acceso.</p>` : ''}`);
  applySidebarBadges();
}
/** Menú horizontal: P2 (familias con icono) + P1 (usuario) en fila navy + fila de pestañas de la familia activa.
 *  Solo se pinta cuando la preferencia es "horizontal"; si no, el <nav id="topnav"> queda oculto. */
function renderTopNav() {
  const topnav = $('#topnav'); if (!topnav) return;
  const horizontal = getMenuLayout() === 'horizontal';
  if (!horizontal) { topnav.hidden = true; return; }
  const { route } = parseHash();
  const groups = navigationGroupsWithFavorites().filter((g) => g.items.length);
  if (!groups.length) { topnav.hidden = true; return; }
  const activeGroup = (horizFamilia && groups.find((g) => g.group === horizFamilia))
    || groups.find((g) => g.items.some((i) => i.route === route)) || groups[0];
  topnav.hidden = false;
  const uname = state.profile?.full_name || state.session?.user?.email || '';
  render($('#topnavGroups'), html`
    <div class="tnav-p2">
      ${groups.map((g) => html`<button type="button" class="tnb ${g.group === activeGroup.group ? 'activo' : ''}" data-fam="${g.group}" data-tip="${g.group}" aria-label="${g.group}" aria-pressed="${String(g.group === activeGroup.group)}">${raw(FAMILY_ICONS[g.key] || FAMILY_ICONS.mas)}<span class="tnb-label">${g.group}</span></button>`)}
    </div>
    <div class="tnav-p1"><button type="button" class="tnav-catalog" id="topnavCatalog" aria-label="Buscar y ver todos mis módulos" aria-controls="sidebar">⌕ <span>Mis módulos</span></button>
      <button type="button" class="tnav-user" id="topnavUserBtn" aria-label="Menú de cuenta de ${uname}" aria-haspopup="menu" aria-expanded="false">
        <span class="avatar tnav-av" aria-hidden="true">${initials(uname)}</span>
        <span class="tnav-nm">${uname}</span>
      </button>
    </div>`);
  render($('#topnavTabs'), html`${activeGroup.items.map((i) => html`<div class="nav-link-row"><a href="#/${i.route}" ${i.route === route ? raw('aria-current="page"') : ''}>${raw(routeIcon(i.route))}<span class="nav-ic-lbl">${i.label}</span>${i.ready ? '' : html`<span class="soon" title="Llega en la Iteración ${i.iteration}">It. ${i.iteration}</span>`}</a>${favoriteButton(i)}</div>`)}`);
  $('#topnavCatalog')?.addEventListener('click', () => { navMapOpen = true; renderNav(); toggleMenu(true); $('#navSearch')?.focus(); });
  $('#topnavUserBtn')?.addEventListener('click', (e) => { e.stopPropagation(); openUserMenu(); });
}
function bindNav() {
  $('#nav').addEventListener('click', (e) => {
    const favorite = e.target.closest('[data-nav-favorite]');
    if (favorite) { changeNavFavorite(favorite); return; }
    if (e.target.closest('#navMapToggle')) { navMapOpen = !navMapOpen; $('#navSearch').value = ''; renderNav(); $('#navMapToggle')?.focus(); return; }
    if (e.target.closest('#navToggleAll')) {
      const { route } = parseHash();
      const groups = visibleNav(state.role, AGENDA_WORKSPACE_ENABLED);
      const activeGroup = groups.find((g) => g.items.some((i) => i.route === route))?.group;
      const anyClosed = groups.some((g) => closedGroups().has(g.group) && g.group !== activeGroup);
      saveClosed(anyClosed ? new Set() : new Set(groups.map((g) => g.group).filter((g) => g !== activeGroup)));
      renderNav();
      $('#navToggleAll')?.focus();
      return;
    }
    const b = e.target.closest('.nav-group-btn'); if (!b) return;
    const set = closedGroups(); const g = b.dataset.group;
    if (b.getAttribute('aria-expanded') === 'true') set.add(g); else set.delete(g);
    saveClosed(set); renderNav();
    $$('#nav .nav-group-btn').find((button) => button.dataset.group === g)?.focus();
  });
  const s = $('#navSearch');
  s.addEventListener('input', renderNav);
  s.addEventListener('keydown', (e) => {
    if (e.key === 'Enter') { const a = $$('#nav a').find((link) => link.getClientRects().length); if (a) { location.hash = a.getAttribute('href'); s.value = ''; } }
    if (e.key === 'Escape') { s.value = ''; renderNav(); }
  });
}
function toggleMenu(open) {
  const restoreCatalogFocus = !open && $('#sidebar')?.contains(document.activeElement);
  $('#sidebar')?.classList.toggle('open', open); $('#scrim')?.classList.toggle('show', open);
  $('#menuBtn')?.setAttribute('aria-expanded', String(open));
  // 28/10/2026: con el menú abierto en móvil, el contenido de atrás (p. ej. la grilla de
  // «Mis módulos») quedaba alcanzable por teclado y lector de pantalla pese a estar oculto
  // visualmente tras el velo. `inert` lo saca del tabulado y de la accesibilidad mientras dure.
  $('#appContent')?.toggleAttribute('inert', !!open);
  if (open && innerWidth < 900) $('#closeSidebar')?.focus({ preventScroll: true });
  if (restoreCatalogFocus) { (getMenuLayout() === 'horizontal' && innerWidth >= 900 ? $('#topnavCatalog') : $('#menuBtn'))?.focus(); }
}
function closeUserMenu() { $('.menu-pop')?.remove(); ['userBtn','topnavUserBtn'].forEach(id => document.getElementById(id)?.setAttribute('aria-expanded', 'false')); }
function openUserMenu() {
  if ($('.menu-pop')) { closeUserMenu(); return; }
  const pop = document.createElement('div');
  pop.className = 'menu-pop'; pop.setAttribute('role', 'menu');
  render(pop, html`<div class="who"><b>${state.profile.full_name || '—'}</b><span>${state.session.user.email}</span><br><span>${state.membership.role_name} · ${state.membership.organization}</span></div>
    <a role="menuitem" href="#/perfil">Mi perfil</a><a role="menuitem" href="#/cambio-clave">Cambiar contraseña</a><a role="menuitem" href="#/seguridad">Seguridad (dos pasos)</a><button role="menuitem" data-theme-next>Tema: ${THEMES[getTheme()]}</button><span class="appearance-label">Color del sidebar</span>${Object.entries(PALETTES).map(([value, label]) => html`<button role="menuitemradio" aria-checked="${getPalette() === value}" data-palette-pick="${value}">${label}${getPalette() === value ? ' ✓' : ''}</button>`)}<span class="appearance-label">Distribución del menú</span>${Object.entries(MENU_LAYOUT_NAME).map(([value, label]) => html`<button role="menuitemradio" aria-checked="${getMenuLayout() === value}" data-menu-layout="${value}">${label}${getMenuLayout() === value ? ' ✓' : ''}</button>`)}<a role="menuitem" href="#/diagnostico">Diagnóstico</a>
    <button role="menuitem" data-out="local">Cerrar sesión</button><button role="menuitem" data-out="global">Cerrar sesión en todos los dispositivos</button>`);
  document.body.appendChild(pop); ['userBtn','topnavUserBtn'].forEach(id => document.getElementById(id)?.setAttribute('aria-expanded', 'true'));
  pop.addEventListener('click', async (e) => {
    if (e.target.closest('[data-theme-next]')) { const order = Object.keys(THEMES); applyTheme(order[(order.indexOf(getTheme()) + 1) % order.length]); e.target.closest('[data-theme-next]').textContent = `Tema: ${THEMES[getTheme()]}`; return; }
    const palPick = e.target.closest('[data-palette-pick]');
    if (palPick) { applyPalette(palPick.dataset.palettePick); closeUserMenu(); openUserMenu(); return; }
    const menuChoice = e.target.closest('[data-menu-layout]');
    if (menuChoice) {
      try{await prepareProgressForUpdate();}catch(error){toast(error.message,'bad');return;}
      setMenuLayout(menuChoice.dataset.menuLayout);
      closeUserMenu(); layout(); route();
      return;
    }
    const b = e.target.closest('[data-out]'); if (b) signOut('salida', b.dataset.out); else closeUserMenu();
  });
  setTimeout(() => document.addEventListener('click', function h(ev) { if (!pop.contains(ev.target)) { closeUserMenu(); document.removeEventListener('click', h); } }), 0);
  pop.querySelector('a').focus();
}

let routeSeq = 0;
let lastFrequentRoute = null;   // evita contar dos veces la misma ruta en re-render
let renderedHash = null;
async function route() {
  const targetHash=location.hash;
  if(renderedHash!==null&&targetHash!==renderedHash){
    try{await prepareProgressForUpdate();}
    catch(error){if(targetHash===location.hash)history.replaceState(null,'',renderedHash);toast(error.message,'bad');return;}
    if(targetHash!==location.hash)return;
  }
  const my = ++routeSeq;
  setDiagRoute(location.hash || '#/');
  horizFamilia = null;
  toggleMenu(false); closeUserMenu(); if ($('#navSearch')) $('#navSearch').value = ''; renderNav();
  const main = $('#main'); const title = $('#pageTitle');
  let r;
  try { r = await resolve(state.role); }
  catch (e) {
    // 5.11.1 · aquí solo se llega si el archivo del módulo no se pudo descargar. Recargar lo resuelve,
    // así que se ofrece el botón en vez de dejar al usuario en un callejón sin salida.
    console.error(e);
    render(main, errorView(e, 'recargar'));
    main.querySelector('[data-retry="recargar"]')?.addEventListener('click', () => location.reload());
    return;
  }
  if (my !== routeSeq) return;
  const setTitle = (t) => { title.textContent = t; document.title = `${t} · SOFA`; };
  const home = homeRoute(state.role, AGENDA_WORKSPACE_ENABLED);
  if (r.kind === 'forbidden' && r.def.route === DEFAULT_ROUTE && home !== DEFAULT_ROUTE) { location.replace(`#/${home}`); return; }
  if (r.kind === 'sinmodulo') {
    setTitle(r.def.label);
    render(main, emptyView('Esta pantalla todavía no está instalada',
      `"${r.def.label}" aparece en tu menú, pero su archivo no está en esta versión de SOFA. No es tu conexión. Avísanos: falta subir la versión nueva del enrutador.`,
      html`<a class="btn primary" href="#/${home}">Volver al inicio</a>`));
    return;
  }
  if (r.kind === 'notfound') { setTitle('No encontrado'); render(main, emptyView('Página no encontrada', 'La dirección no existe.', html`<a class="btn primary" href="#/${home}">Ir al inicio</a>`)); return; }
  if (r.kind === 'forbidden') { setTitle(r.def.label); render(main, emptyView('Sin acceso a este módulo', `Tu rol (${ROLES[state.role]?.name}) no incluye "${r.def.label}". Si lo necesitas, pide al Super Admin que revise tus permisos.`, html`<a class="btn" href="#/${home}">Volver al inicio</a>`)); return; }
  setTitle(r.def.label);
  // «Frecuentes»: cuenta la visita a un módulo real (no en modo soporte, para no mezclar el uso
  // del titular con el del personal que lo ve). No bloquea la navegación si falla el almacenamiento.
  if (!state.viewAs && r.def?.route && r.def.route !== lastFrequentRoute) {
    lastFrequentRoute = r.def.route;
    try { if (recordNavVisit(navScope(), r.def.route)) renderFrequent(); } catch (_) { /* navegador sin almacenamiento */ }
  }
  cmdPalette?.recordVisit(r.def.route);
  render(main, html`<div class="loading-skeleton" aria-busy="true" aria-label="Cargando…">
    <div class="sk-bar sk-title"></div>
    <div class="sk-row"><div class="sk-bar sk-kpi"></div><div class="sk-bar sk-kpi"></div><div class="sk-bar sk-kpi"></div></div>
    <div class="sk-bar sk-table"></div>
  </div>`);
  const ctx = { ...state, def: r.def, arg: r.arg, tab: r.tab || null, setTitle, sb: sb() };
  // 5.31.0 · Si el módulo declara tabs, pintar la barra de navegación interna antes del contenido.
  if (r.tabs && r.tabs.length && !r.arg) {
    const tabBar = html`<nav class="module-tabs" role="tablist" aria-label="Vistas de ${r.def.label}">
      ${r.tabs.map((t) => html`<a href="#/${r.def.route}/${t.key}" role="tab" aria-selected="${String(t.key === r.tab)}" class="${t.key === r.tab ? 'active' : ''}">${t.label}${t.badge ? html`<span class="mtab-badge">${t.badge}</span>` : ''}</a>`)}
    </nav>`;
    render(main, html`${tabBar}<div id="tabContent"></div>`);
    const tabContent = $('#tabContent', main);
    try { await r.mod.render(tabContent, ctx); }
    catch (e) { console.error(e); render(tabContent, errorView(e)); }
  } else {
    try { await r.mod.render(main, ctx); }
    catch (e) { console.error(e); render(main, errorView(e)); }
  }
  if (my === routeSeq) {
    renderedHash=targetHash; main.focus({ preventScroll: true });
    pushRecentRoute(r.def.route, r.def.label); renderActivityFeed();
    updateTopbarCrumb(r.def);
  }
}

/** CX Hub · Breadcrumb contextual — muestra la familia del módulo activo en el topbar (solo
 *  en modo lateral, donde el sidebar ya muestra la navegación completa y el topbar queda limpio). */
function updateTopbarCrumb(def) {
  const crumb = $('#topbarCrumb'); if (!crumb) return;
  if (getMenuLayout() !== 'lateral') { crumb.textContent = ''; return; }
  const groups = visibleNav(state.role, AGENDA_WORKSPACE_ENABLED);
  const family = groups.find((g) => g.items.some((i) => i.route === def?.route));
  crumb.textContent = family ? family.group : '';
}

function swUpdateBanner() {
  if (document.querySelector('.sw-update-banner')) return;
  const bar = document.createElement('div');
  bar.className = 'sw-update-banner';
  bar.setAttribute('role', 'status');
  bar.innerHTML = '<span>Hay una versión nueva de SOFA. Puede continuar trabajando.</span> <button type="button">Guardar progreso y actualizar</button>';
  bar.style.cssText = 'position:fixed;left:0;right:0;bottom:0;z-index:9999;background:var(--navy,#223A5D);color:#fff;padding:10px 16px;display:flex;gap:12px;align-items:center;justify-content:center;font:14px/1.4 system-ui,sans-serif';
  bar.querySelector('button').style.cssText = 'padding:6px 14px;border-radius:6px;border:0;background:#fff;color:var(--navy,#223A5D);font-weight:600;cursor:pointer';
  bar.querySelector('button').addEventListener('click', async () => {
    const button=bar.querySelector('button');button.disabled=true;button.textContent='Comprobando progreso…';
    try {
      await prepareProgressForUpdate();
      const url = new URL(location.href); url.searchParams.set('release', APP_VERSION); location.replace(url);
    } catch(error) {
      bar.querySelector('span').textContent=error.message;button.disabled=false;button.textContent='Volver a intentar la actualización';
    }
  });
  document.body.appendChild(bar);
}

function registerSW() {
  if (!('serviceWorker' in navigator) || location.protocol !== 'https:') return;
  // 5.23.1 · Antes se registraba sin updateViaCache: el navegador podía comparar contra una copia
  // de sw.js guardada en su caché HTTP normal y nunca detectar que había una versión nueva —
  // sobre todo en una PWA instalada, donde el navegador revisa actualizaciones con poca frecuencia.
  // Con 'none', cada revisión de actualización pide sw.js siempre a la red.
  navigator.serviceWorker.register(`sw.js?v=${encodeURIComponent(APP_VERSION)}`, { updateViaCache: 'none' }).then((reg) => {
    reg.addEventListener('updatefound', () => {
      const w = reg.installing;
      w?.addEventListener('statechange', () => { if (w.state === 'installed' && navigator.serviceWorker.controller) swUpdateBanner(); });
    });
    // Revisa de inmediato al abrir (no solo cuando el navegador decida hacerlo) y cada vez que
    // la pestaña vuelve a estar visible: en una app instalada puede quedar abierta días.
    reg.update().catch(() => {});
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') reg.update().catch(() => {}); });
  }).catch((e) => console.warn('SW', e));
}

boot();
