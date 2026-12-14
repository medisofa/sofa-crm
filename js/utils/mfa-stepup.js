/**
 * SOFA · 5.69.0 · Step-up MFA automático para acciones strict.
 *
 * Las 14 RPCs del inventario strict (ver 20261212_mfa_fresh_strict_gate.sql)
 * exigen sesión aal2 FRESCA — es decir, código TOTP verificado en esta
 * sesión, NO "trusted device". Al llamarse desde una sesión aal1 (típico
 * en un equipo de confianza) devuelven:
 *   error.code    = '42501'
 *   error.details = 'mfa_fresh_required:<nombre_op>'
 *
 * Este helper envuelve una llamada RPC y:
 *   1. La ejecuta.
 *   2. Si el error es mfa_fresh_required, abre el modal "Verificación
 *      requerida para esta acción" y pide el código TOTP.
 *   3. Eleva la sesión a aal2 con mfa.challengeAndVerify.
 *   4. Reintenta la RPC UNA vez.
 *
 * Uso:
 *   import { withStepUp } from '../utils/mfa-stepup.js';
 *   const { data, error } = await withStepUp(() =>
 *     sb().rpc('set_fee_scheme', { p_org, p_mode, p_fixed, p_rate, p_from })
 *   );
 *
 * El caller sigue usando el patrón { data, error } habitual. Si el usuario
 * cancela el modal, se devuelve el error original: la UI muestra el mensaje
 * del gate y puede ofrecer reintentar.
 */

import { sb } from '../supabase.js';

/** ¿El error es el gate strict? */
export function isMfaFreshRequired(error) {
  if (!error) return false;
  if (error.code !== '42501') return false;
  const d = String(error.details || error.detail || error.hint || error.message || '');
  return /mfa_fresh_required/i.test(d);
}

/** Lee el factor TOTP verificado. null si el usuario no tiene factor. */
async function getVerifiedFactor() {
  try {
    const { data, error } = await sb().auth.mfa.listFactors();
    if (error) return null;
    const totp = (data?.totp || []).filter((x) => x.status === 'verified');
    return totp[0] || null;
  } catch (_) { return null; }
}

/** Modal con input de 6 dígitos. Resuelve a true si el usuario verificó aal2, false si canceló.
 *  Exportada también como `askStepUpCode` para uso directo desde el interceptor de supabase.js. */
export function askStepUpCode(operation) { return askCode(operation); }
function askCode(operation) {
  return new Promise((resolve) => {
    // Overlay. No usamos la librería de modales del repo para no acoplar;
    // este helper se activa sólo en acciones strict, poco frecuentes.
    const back = document.createElement('div');
    back.setAttribute('role', 'dialog');
    back.setAttribute('aria-label', 'Verificación en dos pasos requerida');
    back.style.cssText = 'position:fixed;inset:0;background:rgba(10,20,32,.55);display:flex;align-items:center;justify-content:center;z-index:9999;padding:16px';
    const card = document.createElement('div');
    card.style.cssText = 'background:#fff;color:#1d2733;border-radius:12px;max-width:380px;width:100%;padding:20px 22px;box-shadow:0 20px 50px rgba(0,0,0,.25);font-family:inherit';
    card.innerHTML = `
      <h2 style="margin:0 0 6px;font-size:1.1rem">Verificación en dos pasos</h2>
      <p style="margin:0 0 14px;color:#5b6674;font-size:13px;line-height:1.45">
        Para esta acción (${escapeHtml(operation || 'acción protegida')}) necesitamos confirmar tu identidad con el código de tu app autenticadora, aunque este equipo sea de confianza.
      </p>
      <label for="stepup-code" style="display:block;font-size:12px;color:#5b6674;margin-bottom:4px">Código de 6 dígitos</label>
      <input id="stepup-code" type="text" inputmode="numeric" autocomplete="one-time-code" maxlength="6" pattern="\\d{6}" placeholder="000000"
             style="width:100%;font-size:1.3rem;letter-spacing:.25em;text-align:center;padding:10px;border:1px solid #d8dde3;border-radius:8px;outline:none">
      <div id="stepup-msg" aria-live="polite" style="min-height:1.2em;font-size:12px;color:#c0392b;margin-top:6px"></div>
      <div style="display:flex;gap:8px;justify-content:flex-end;margin-top:14px">
        <button type="button" id="stepup-cancel" style="padding:8px 14px;background:#fff;color:#334;border:1px solid #d8dde3;border-radius:8px;cursor:pointer">Cancelar</button>
        <button type="button" id="stepup-ok" style="padding:8px 14px;background:#223A5D;color:#fff;border:none;border-radius:8px;cursor:pointer;font-weight:600">Verificar</button>
      </div>
    `;
    back.appendChild(card);
    document.body.appendChild(back);
    const code = card.querySelector('#stepup-code');
    const msg = card.querySelector('#stepup-msg');
    const ok = card.querySelector('#stepup-ok');
    const cancel = card.querySelector('#stepup-cancel');
    setTimeout(() => code.focus(), 0);

    const cleanup = (verified) => { try { back.remove(); } catch (_) {} resolve(!!verified); };
    cancel.addEventListener('click', () => cleanup(false));
    back.addEventListener('click', (e) => { if (e.target === back) cleanup(false); });
    document.addEventListener('keydown', function esc(e) {
      if (e.key === 'Escape') { document.removeEventListener('keydown', esc); cleanup(false); }
    });

    async function go() {
      const value = String(code.value || '').trim();
      if (!/^\d{6}$/.test(value)) { msg.textContent = 'Escribe los 6 dígitos que muestra tu app.'; return; }
      ok.disabled = true;
      msg.textContent = 'Verificando…';
      msg.style.color = '#5b6674';
      try {
        const factor = await getVerifiedFactor();
        if (!factor) { msg.style.color = '#c0392b'; msg.textContent = 'No tienes verificación en dos pasos activada. Ve a Mi cuenta › Seguridad.'; ok.disabled = false; return; }
        const { error } = await sb().auth.mfa.challengeAndVerify({ factorId: factor.id, code: value });
        if (error) { msg.style.color = '#c0392b'; msg.textContent = /invalid|expired/i.test(error.message || '') ? 'Código inválido o vencido. Espera el siguiente y vuelve a intentar.' : (error.message || 'No se pudo verificar.'); ok.disabled = false; code.select(); return; }
        cleanup(true);
      } catch (e) {
        msg.style.color = '#c0392b'; msg.textContent = 'No se pudo verificar. Vuelve a intentar.'; ok.disabled = false;
      }
    }
    ok.addEventListener('click', go);
    code.addEventListener('keydown', (e) => { if (e.key === 'Enter') { e.preventDefault(); if (!ok.disabled) go(); } });
  });
}

function escapeHtml(s) {
  return String(s == null ? '' : s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
}

/** Nombre de operación legible a partir del detail del error. */
function opName(err) {
  const d = String(err?.details || err?.detail || '');
  const m = /mfa_fresh_required:([a-z0-9_]+)/i.exec(d);
  if (!m) return null;
  return m[1].replace(/_/g, ' ');
}

/**
 * Envoltorio para una llamada RPC. El callback debe devolver una Promise
 * que resuelva a `{ data, error }` (lo que devuelve sb().rpc(...)).
 * Si el error es mfa_fresh_required, abre el modal, verifica aal2 y
 * reintenta UNA vez. Transparente al caller.
 */
export async function withStepUp(rpcCall) {
  let res;
  try { res = await rpcCall(); }
  catch (e) { return { data: null, error: e }; }
  if (!isMfaFreshRequired(res?.error)) return res;
  const verified = await askCode(opName(res.error));
  if (!verified) return res;
  try { return await rpcCall(); }
  catch (e) { return { data: null, error: e }; }
}
