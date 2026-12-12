/**
 * SOFA · 5.50.0 · Equipos de confianza (trusted devices).
 * Permite a un usuario marcar un dispositivo como de confianza por 60 días para
 * saltarse MFA en logins subsiguientes. El token raw solo se guarda en
 * localStorage del navegador; la base guarda el hash SHA-256 y expira en 60 días.
 */
import { sb } from '../supabase.js';

const must = ({ data, error }) => { if (error) throw error; return data; };

/** Registra este dispositivo como de confianza. Requiere sesión AAL2 real.
 *  Devuelve el token raw UNA VEZ: hay que guardarlo en localStorage. */
export async function registerTrustedDevice(label, userAgent) {
  const rows = must(await sb().rpc('register_trusted_device', {
    p_label: (label || '').trim() || null,
    p_user_agent: (userAgent || navigator.userAgent || '').slice(0, 300) || null,
  }));
  // RPC devuelve setof — un solo row
  const row = Array.isArray(rows) ? rows[0] : rows;
  return row;   // { id, device_token, expires_at }
}

/** Lista de dispositivos activos del usuario para la pantalla de Perfil. */
export async function listMyTrustedDevices() {
  return must(await sb().rpc('list_my_trusted_devices'));
}

/** Revoca un dispositivo. Después del próximo relogin, pedirá MFA de nuevo. */
export async function revokeTrustedDevice(id) {
  must(await sb().rpc('revoke_trusted_device', { p_id: id }));
  return true;
}

/** Revoca TODOS los dispositivos de confianza del usuario. */
export async function revokeAllMyTrustedDevices(reason = 'user_revoke_all') {
  return must(await sb().rpc('revoke_all_my_trusted_devices', { p_reason: reason }));
}

/** Renombra el apodo de un dispositivo. */
export async function renameTrustedDevice(id, label) {
  must(await sb().rpc('rename_trusted_device', { p_id: id, p_label: label || null }));
  return true;
}

/** ¿Esta sesión puede saltarse MFA? (true si AAL2 real o trusted device vigente
 *  cuyo header llegó con el request). Usado por entrada-mfa.js para decidir si
 *  pedir el código TOTP o no. */
export async function myMfaOk() {
  const { data, error } = await sb().rpc('my_mfa_ok');
  if (error) return false;   // falla cerrado: si no puedo preguntar, pido MFA
  return data === true;
}

/** 5.69.0 · ¿Esta sesión pasa el gate STRICT (aal2 real, ignora trusted device)?
 *  Usado por la UI para decidir preventivamente si una acción strict pedirá
 *  step-up antes de intentarla. Las acciones strict están listadas en
 *  supabase/migrations/20261212_mfa_fresh_strict_gate.sql. */
export async function myMfaFresh() {
  const { data, error } = await sb().rpc('my_mfa_fresh');
  if (error) return false;   // falla cerrado
  return data === true;
}
