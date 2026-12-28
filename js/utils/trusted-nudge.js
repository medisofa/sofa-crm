/**
 * SOFA · 5.72.0 · Nudge sutil para incentivar "Confiar en este equipo".
 *
 * Para los usuarios con TOTP verificado que escriben el código en cada acceso
 * pero no marcaron confianza en la pantalla post-verificación, mostramos un
 * aviso a partir del 2.º acceso consecutivo sin confiar. El aviso ofrece
 * confiar inline o descartar el aviso para siempre.
 *
 * Diseño:
 *   - Contador `localStorage['sofa-mfa-noconfio-count']`: incrementa en cada
 *     entrada MFA sin elegir "Sí, confiar". Se resetea al marcar confianza.
 *   - Flag `localStorage['sofa-trust-nudge-dismissed']`: si está en '1',
 *     el banner nunca más se muestra.
 *   - El banner solo aparece si: counter ≥ 2, flag ausente, sesión aal2,
 *     no hay `TRUSTED_TOKEN_KEY` en localStorage (si ya hay token, el usuario
 *     ya confía — no hay nada que proponer).
 *   - Un único banner por sesión: se inserta al final del arranque de app.js
 *     y se auto-desmonta tras elegir o descartar.
 *
 * Persistencia:
 *   - Todo en localStorage: nada toca la base de datos. El counter y el flag
 *     son locales a este navegador — intencional, porque la decisión de
 *     confiar es del dispositivo concreto, no del usuario globalmente.
 */

const COUNTER_KEY = 'sofa-mfa-noconfio-count';
const DISMISSED_KEY = 'sofa-trust-nudge-dismissed';
const TRUSTED_TOKEN_KEY = 'sofa-trusted-device'; // debe coincidir con js/supabase.js

/** Incrementa el contador de entradas MFA sin confiar. Llamar al elegir
 *  "No, pedir el código cada vez" tras verificar aal2. */
export function noteMfaEntryWithoutTrust() {
  try {
    const n = parseInt(window.localStorage.getItem(COUNTER_KEY) || '0', 10) || 0;
    window.localStorage.setItem(COUNTER_KEY, String(n + 1));
  } catch (_) { /* privacy mode: el nudge simplemente no aparecerá */ }
}

/** Resetea el contador. Llamar al elegir "Sí, confiar" (el device ya se
 *  registró con éxito) o al revocar manualmente la confianza — en ambos
 *  casos el usuario tomó una decisión informada y no tiene sentido
 *  sugerirle de nuevo. */
export function resetMfaEntryCounter() {
  try { window.localStorage.removeItem(COUNTER_KEY); }
  catch (_) { /* best-effort */ }
}

/** Marca el nudge como descartado permanentemente. */
export function dismissTrustedNudgeForever() {
  try { window.localStorage.setItem(DISMISSED_KEY, '1'); }
  catch (_) { /* best-effort */ }
}

/** ¿Hay un trusted token local vigente? Si sí, no hay nada que ofrecer. */
function hasTrustedToken() {
  try { return !!window.localStorage.getItem(TRUSTED_TOKEN_KEY); }
  catch (_) { return false; }
}

/** Lee el counter actual. */
function currentCount() {
  try { return parseInt(window.localStorage.getItem(COUNTER_KEY) || '0', 10) || 0; }
  catch (_) { return 0; }
}

/** ¿El usuario descartó el nudge antes? */
function isDismissed() {
  try { return window.localStorage.getItem(DISMISSED_KEY) === '1'; }
  catch (_) { return true; /* privacy mode: no molestar */ }
}

/** Entra en acción al arrancar app.js. Si corresponde, dibuja un banner
 *  flotante abajo-derecha con dos acciones: "Confiar ahora" / "No, gracias".
 *  No bloquea; se puede ignorar y se queda hasta que el usuario decida o
 *  recargue la página.
 *
 *  @param {object} opts
 *  @param {string|null} opts.currentAal - El AAL actual de la sesión ('aal1'|'aal2').
 *    Si no es 'aal2', no se muestra (no se puede registrar un trusted device sin aal2).
 */
export async function maybeShowTrustedNudge({ currentAal } = {}) {
  if (currentAal !== 'aal2') return;
  if (isDismissed()) return;
  if (hasTrustedToken()) return;
  if (currentCount() < 2) return;

  // Evitar dibujarlo dos veces si por error se llama repetido.
  if (document.getElementById('sofa-trust-nudge')) return;

  const back = document.createElement('div');
  back.id = 'sofa-trust-nudge';
  back.setAttribute('role', 'region');
  back.setAttribute('aria-label', 'Confiar en este equipo');
  back.style.cssText = [
    'position:fixed', 'right:16px', 'bottom:16px',
    'max-width:360px', 'width:calc(100% - 32px)',
    'background:var(--card-bg,#fff)', 'color:var(--fg,#1d2733)',
    'border:1px solid var(--line,#d8dde3)', 'border-radius:12px',
    'box-shadow:0 10px 30px rgba(0,0,0,.14)',
    'padding:16px 18px', 'font-family:inherit', 'z-index:9000',
    'font-size:14px', 'line-height:1.45'
  ].join(';');

  back.innerHTML = `
    <div style="display:flex;gap:10px;align-items:flex-start;margin-bottom:10px">
      <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="#223A5D" stroke-width="2"
           stroke-linecap="round" stroke-linejoin="round" style="flex:0 0 auto;margin-top:2px" aria-hidden="true">
        <path d="M12 2l8 3v6c0 5-3.5 8.5-8 11-4.5-2.5-8-6-8-11V5z"/>
        <path d="M8.5 12l2.5 2.5 4.5-5"/>
      </svg>
      <div>
        <b>¿Dejar de pedirte el código en este equipo?</b>
        <div style="color:#5b6674;font-size:13px;margin-top:4px">
          Puedes marcar este dispositivo como de confianza por 60 días. Sólo si es tu equipo personal.
        </div>
      </div>
    </div>
    <div id="sofa-nudge-msg" aria-live="polite" style="min-height:1.1em;font-size:12px;color:#c0392b;margin:6px 0"></div>
    <div style="display:flex;gap:8px;justify-content:flex-end;flex-wrap:wrap">
      <button id="sofa-nudge-later" type="button"
        style="padding:8px 12px;background:transparent;border:0;color:#5b6674;cursor:pointer;font-size:13px">
        No volver a sugerirlo
      </button>
      <button id="sofa-nudge-ok" type="button"
        style="padding:9px 14px;background:#223A5D;color:#fff;border:0;border-radius:8px;cursor:pointer;font-weight:600">
        Confiar ahora
      </button>
    </div>
  `;

  const cleanup = () => { try { back.remove(); } catch (_) { /* ya removido */ } };

  back.querySelector('#sofa-nudge-later').addEventListener('click', () => {
    dismissTrustedNudgeForever();
    cleanup();
  });

  back.querySelector('#sofa-nudge-ok').addEventListener('click', async () => {
    const ok = back.querySelector('#sofa-nudge-ok');
    const later = back.querySelector('#sofa-nudge-later');
    const msg = back.querySelector('#sofa-nudge-msg');
    ok.disabled = true; later.disabled = true;
    msg.style.color = '#5b6674';
    msg.textContent = 'Registrando este equipo…';
    try {
      const error = await trustCurrentDevice();
      if (error) {
        msg.style.color = '#c0392b';
        msg.textContent = error;
        ok.disabled = false; later.disabled = false;
        return;
      }
      msg.style.color = '#1d6b3a';
      msg.textContent = 'Listo. Recargando…';
      setTimeout(() => location.reload(), 600);
    } catch (e) {

      msg.style.color = '#c0392b';
      msg.textContent = 'No se pudo registrar el equipo. Vuelve a intentarlo.';
      ok.disabled = false; later.disabled = false;
    }
  });

  document.body.appendChild(back);
}

// Ambos avisos deben confirmar la persistencia antes de anunciar el registro.
export async function trustCurrentDevice() {
  const [{ registerTrustedDevice, revokeTrustedDevice }, { promoteSessionToPersistent }, { describeDevice }] = await Promise.all([
    import('../services/auth-devices.js'), import('../supabase.js'), import('./user-agent.js')
  ]);
  let row;
  try {
    row = await registerTrustedDevice(describeDevice(navigator.userAgent).slice(0, 80), navigator.userAgent);
  } catch (error) {
    if (error?.code === '23514') return 'Alcanzaste el límite de 10 equipos. Revoca uno en Mi cuenta › Seguridad.';
    if (error?.code === '42501') return 'Para confiar en este equipo, vuelve a iniciar sesión y verifica el código.';
    return 'No se pudo registrar el equipo. Comprueba la conexión y vuelve a intentarlo.';
  }
  if (!promoteSessionToPersistent(row?.device_token)) {
    if (row?.id) {
      try { await revokeTrustedDevice(row.id); }
      catch { return 'No se pudo guardar la confianza. Revisa los equipos registrados en Mi cuenta › Seguridad.'; }
    }
    return row?.device_token
      ? 'No se guardó la confianza. Permite el almacenamiento de este sitio y vuelve a intentarlo.'
      : 'El servidor no confirmó el registro. Vuelve a intentarlo.';
  }
  resetMfaEntryCounter();
  return null;
}
