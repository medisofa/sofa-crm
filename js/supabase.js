/**
 * SOFA · Cliente de Supabase (supabase-js 2.117.2, copia local en /vendor). 4.7.0: sesión en sessionStorage (SEG-22).
 * La librería se sirve desde el propio repositorio: no depende de un CDN
 * externo y la versión queda fija.
 */
import { APP_VERSION } from './version.js';
import { CONFIG } from './config.js';

/**
 * Normaliza la URL del proyecto: quita espacios, barras finales y rutas como
 * /rest/v1 que a veces se copian junto con la URL.
 */
export function projectUrl() {
  let u = String(CONFIG.SUPABASE_URL || '').trim().replace(/^['"]|['"]$/g, '');
  u = u.replace(/\/(rest|auth|storage|realtime)\/v1.*$/i, '').replace(/\/+$/, '');
  return u.toLowerCase();
}
const publishableKey = () => String(CONFIG.SUPABASE_PUBLISHABLE_KEY || '').trim();
const shown = (v) => (v ? `«${v}»` : '(vacío)');

/** Devuelve un texto con el problema de configuración, o null si está bien. */
export function configProblem() {
  const url = projectUrl();
  const key = publishableKey();
  const dash = /supabase\.com\/dashboard\/project\/([a-z0-9]+)/i.exec(url);
  if (dash) return `En js/config.js se pegó la dirección del panel de Supabase ${shown(url)}. La Project URL de tu proyecto es https://${dash[1].toLowerCase()}.supabase.co`;
  if (!url || url.includes('tu-proyecto')) return `Falta la URL del proyecto de Supabase en js/config.js. Valor leído: ${shown(url)}.`;
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$/.test(url)) return `La URL de js/config.js no tiene el formato https://xxxx.supabase.co. Valor leído: ${shown(url)}.`;
  if (!key || key.includes('REEMPLAZAR')) return 'Falta la clave publicable de Supabase en js/config.js.';
  if (key.startsWith('sb_secret_')) return 'PELIGRO: js/config.js contiene una Secret key. Bórrala de inmediato, rótala en Supabase y usa la clave publicable (sb_publishable_...).';
  const parts = key.split('.');
  if (parts.length === 3) {
    try {
      const payload = JSON.parse(atob(parts[1].replace(/-/g, '+').replace(/_/g, '/')));
      if (payload.role === 'service_role') return 'PELIGRO: js/config.js contiene la clave service_role. Bórrala de inmediato, rótala en Supabase y usa la clave publicable.';
    } catch { /* no es un JWT legible */ }
  } else if (!key.startsWith('sb_publishable_')) {
    return `La clave de js/config.js no parece una clave publicable de Supabase (debe empezar con sb_publishable_). Empieza con ${shown(key.slice(0, 15))}.`;
  }
  return null;
}

/**
 * 4.7.0 (SEG-22) · La sesión vive en sessionStorage: se borra al cerrar la pestaña o el navegador (antes quedaba en localStorage).
 * Transición: si la pantalla de ingreso (login.html) todavía la guardó en localStorage, aquí se mueve a sessionStorage una sola vez
 * y se borra de localStorage. Si el navegador no deja usar sessionStorage, la sesión queda en memoria (se pierde al recargar).
 *
 * 5.50.0 · Equipos de confianza: si el usuario marcó "Recordar en este equipo",
 *   la sesión va a localStorage (persistentStorage) y sobrevive al cerrar el
 *   navegador por 60 días. El trusted device token también vive en localStorage
 *   bajo TRUSTED_TOKEN_KEY y viaja como header x-sofa-trusted-device en cada
 *   request; el servidor valida con app.mfa_ok() para aceptar sesión AAL1 como
 *   si fuera AAL2 cuando el token es válido.
 */
const AUTH_KEY = 'sofa-auth';
export const TRUSTED_TOKEN_KEY = 'sofa-trusted-device';
const memoria = new Map();

export const sesionStorage = {
  getItem(k) {
    try {
      const v = window.sessionStorage.getItem(k);
      if (v != null) return v;
      if (k === AUTH_KEY || k.startsWith(AUTH_KEY + '-')) {   // sesión que dejó el ingreso en localStorage
        const viejo = window.localStorage.getItem(k);
        if (viejo != null) { window.sessionStorage.setItem(k, viejo); window.localStorage.removeItem(k); return viejo; }
      }
      return null;
    } catch (_) { return memoria.has(k) ? memoria.get(k) : null; }
  },
  setItem(k, v) {
    try { window.sessionStorage.setItem(k, v); try { window.localStorage.removeItem(k); } catch (_) { /* sin efecto */ } }
    catch (_) { memoria.set(k, v); }
  },
  removeItem(k) {
    memoria.delete(k);
    try { window.sessionStorage.removeItem(k); } catch (_) { /* sin efecto */ }
    try { window.localStorage.removeItem(k); } catch (_) { /* sin efecto */ }
  }
};

/** 5.50.0 · Storage que SIEMPRE usa localStorage. Se usa cuando el usuario marcó
 *  "Recordar en este equipo": la sesión sobrevive al cerrar el navegador. */
export const persistentStorage = {
  getItem(k) { try { return window.localStorage.getItem(k); } catch (_) { return memoria.has(k) ? memoria.get(k) : null; } },
  setItem(k, v) { try { window.localStorage.setItem(k, v); try { window.sessionStorage.removeItem(k); } catch (_) {} } catch (_) { memoria.set(k, v); } },
  removeItem(k) { memoria.delete(k); try { window.localStorage.removeItem(k); } catch (_) {} try { window.sessionStorage.removeItem(k); } catch (_) {} }
};

/** Lee el token del trusted device actual (null si este equipo no es de confianza). */
export function trustedToken() {
  try { return window.localStorage.getItem(TRUSTED_TOKEN_KEY); } catch (_) { return null; }
}

/** Guarda el token del trusted device y migra la sesión de Supabase de
 *  sessionStorage a localStorage para que sobreviva al cerrar el navegador.
 *  Debe llamarse ANTES de recrear el cliente (location.reload). */
export function promoteSessionToPersistent(token) {
  if (typeof token !== 'string' || !/^[a-f0-9]{96}$/.test(token)) return false;
  const previous = new Map();
  const sessionKeys = [];
  try {
    const local = window.localStorage, session = window.sessionStorage;
    const save = (key, value) => {
      previous.set(key, local.getItem(key));
      local.setItem(key, value);
      if (local.getItem(key) !== value) throw new Error('No se confirmó el almacenamiento');
    };
    // La sesión puede ser persistente si se está renovando la confianza.
    if (!session.getItem(AUTH_KEY) && !local.getItem(AUTH_KEY)) return false;
    for (let i = 0; i < session.length; i++) {
      const k = session.key(i);
      if (k === AUTH_KEY || k?.startsWith(AUTH_KEY + '-')) {
        save(k, session.getItem(k));
        sessionKeys.push(k);
      }
    }
    save(TRUSTED_TOKEN_KEY, token);
  } catch {
    for (const [key, value] of previous) {
      try {
        if (value == null) window.localStorage.removeItem(key);
        else window.localStorage.setItem(key, value);
      } catch { /* El navegador bloqueó el almacenamiento. */ }
    }
    return false;
  }
  for (const key of sessionKeys) {
    try { window.sessionStorage.removeItem(key); } catch { /* La copia persistente ya está verificada. */ }
  }
  return true;
}

/** Borra el estado local de confianza en este equipo. La fila en trusted_devices
 *  debe revocarse con revokeTrustedDevice(id) por separado (RPC). */
export function clearTrustedDevice() {
  try { window.localStorage.removeItem(TRUSTED_TOKEN_KEY); } catch (_) {}
  try {
    for (let i = window.localStorage.length - 1; i >= 0; i--) {
      const k = window.localStorage.key(i);
      if (k === AUTH_KEY || (k && k.startsWith(AUTH_KEY + '-'))) window.localStorage.removeItem(k);
    }
  } catch (_) {}
}

let client = null;
/** Cliente único de Supabase (null si la configuración no es válida). */
export function sb() {
  if (client) return client;
  if (configProblem()) return null;
  if (!window.supabase || typeof window.supabase.createClient !== 'function') {
    throw new Error('No se cargó la librería de Supabase (vendor/supabase-js).');
  }
  const token = trustedToken();
  const storage = token ? persistentStorage : sesionStorage;
  const headers = { 'x-sofa-client': `web/${APP_VERSION}` };
  if (token) headers['x-sofa-trusted-device'] = token;
  client = window.supabase.createClient(projectUrl(), publishableKey(), {
    auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true, storageKey: AUTH_KEY, storage },
    global: { headers }
  });
  installStepUpInterceptor(client);
  return client;
}

/**
 * 5.69.0 · Interceptor global de RPCs: si una RPC strict devuelve 42501 con
 * detail «mfa_fresh_required», abre el modal del step-up MFA (import diferido
 * para no cargar la UI si nunca se usa) y reintenta UNA vez. Transparente
 * a todos los call sites de servicios: no hay que envolver cada rpc().
 *
 * No afecta a RPCs que fallan por otras razones; sólo entra en acción cuando
 * el gate `app.require_mfa_fresh()` del servidor lo pide. Si el usuario
 * cancela el modal, se devuelve el error original.
 */
function installStepUpInterceptor(cli) {
  const original = cli.rpc.bind(cli);
  cli.rpc = function (fn, params, options) {
    const builder = original(fn, params, options);
    // El builder de supabase-js es thenable. Interceptamos .then para
    // atrapar el resultado final. Preservamos el chaining (.select, .single)
    // devolviendo el mismo builder cuando no hay step-up pendiente.
    const origThen = builder.then.bind(builder);
    builder.then = function (onFulfilled, onRejected) {
      return origThen(async (res) => {
        if (!res || !res.error) return onFulfilled ? onFulfilled(res) : res;
        const d = String(res.error.details || res.error.detail || res.error.hint || '');
        if (res.error.code !== '42501' || !/mfa_fresh_required/i.test(d)) {
          return onFulfilled ? onFulfilled(res) : res;
        }
        // Step-up MFA → reintento UNA vez. Modal cargado bajo demanda.
        try {
          const mod = await import('./utils/mfa-stepup.js');
          const verified = await mod.askStepUpCode(opFromDetails(d));
          if (!verified) return onFulfilled ? onFulfilled(res) : res;
          let retried;
          try { retried = await original(fn, params, options); }
          catch (e) { retried = { data: null, error: e }; }
          return onFulfilled ? onFulfilled(retried) : retried;
        } catch (_) {
          return onFulfilled ? onFulfilled(res) : res;
        }
      }, onRejected);
    };
    return builder;
  };
}

function opFromDetails(d) {
  const m = /mfa_fresh_required:([a-z0-9_]+)/i.exec(d || '');
  return m ? m[1].replace(/_/g, ' ') : null;
}
