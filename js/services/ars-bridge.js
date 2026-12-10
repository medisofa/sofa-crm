/** SOFA · ARS Portal Bridge (5.68.10)
 * Funciones para abrir el portal PSS de una ARS y copiar los datos del paciente
 * al portapapeles con un solo clic desde la pantalla de captura.
 */
import { ARS_PORTAL_DEFAULTS } from '../config/ars-portals.js';

/**
 * Valida que la URL sea https:// absoluta y sin espacios.
 * Defense-in-depth: la BD ya tiene CHECK ars_portal_url_https_only, pero el
 * cliente debe fail-closed para defender contra:
 *   - DEFAULTS mal configurados en código (ARS_PORTAL_DEFAULTS)
 *   - URLs legacy residuales si el CHECK se desactivara en algún entorno
 *   - window.open(javascript:...) XSS vector
 * Acepta: https://host[/path][?query][#hash]
 * Rechaza: javascript:, data:, http://, about:, file:, vbscript:, cadenas con espacios.
 * @param {unknown} url
 * @returns {boolean}
 */
export function isSafePortalUrl(url) {
  if (typeof url !== 'string' || url.length === 0) return false;
  // Rechaza cualquier whitespace (incluyendo \n, \t) que pudiera romper el parser
  if (/[\s\u0000-\u001f]/.test(url)) return false;
  let parsed;
  try { parsed = new URL(url); } catch (_) { return false; }
  // Solo https — bloquea javascript:, data:, http:, vbscript:, file:, about:
  if (parsed.protocol !== 'https:') return false;
  // Rechaza credenciales embebidas (user:pass@host) que ofuscan el destino real
  if (parsed.username || parsed.password) return false;
  return true;
}

/**
 * Resuelve la URL del portal PSS para una ARS.
 * Prioridad: portal_url de BD → ARS_PORTAL_DEFAULTS → null
 * Fail-closed: devuelve null si la URL candidata no pasa isSafePortalUrl().
 * @param {{ code?: string, portal_url?: string }} ars
 * @returns {string|null}
 */
export function resolvePortalUrl(ars) {
  const candidate = ars?.portal_url
    || (ars?.code && ARS_PORTAL_DEFAULTS[ars.code])
    || null;
  if (!candidate) return null;
  return isSafePortalUrl(candidate) ? candidate : null;
}

/**
 * Construye el payload de texto plano con los datos relevantes del claim.
 * Los campos vacíos se omiten.
 * @param {{ name: string }} ars
 * @param {{ member?: string, patientDoc?: string, patientName?: string, serviceDate?: string, diagnosis?: string, procedureName?: string, simon?: string, cups?: string }} claim
 * @returns {string}
 */
export function buildPortalPayload(ars, claim = {}) {
  const lines = [`ARS: ${ars?.name || ''}`];
  if (claim.member)        lines.push(`NSS: ${claim.member}`);
  if (claim.patientDoc)    lines.push(`Cédula: ${claim.patientDoc}`);
  if (claim.patientName)   lines.push(`Paciente: ${claim.patientName}`);
  if (claim.serviceDate)   lines.push(`Fecha: ${claim.serviceDate}`);
  if (claim.diagnosis)     lines.push(`Diagnóstico CIE-10: ${claim.diagnosis}`);
  if (claim.procedureName) lines.push(`Servicio: ${claim.procedureName}`);
  if (claim.simon)         lines.push(`SIMON: ${claim.simon}`);
  if (claim.cups)          lines.push(`CUPS: ${claim.cups}`);
  return lines.join('\n');
}

/**
 * Copia texto al portapapeles.
 * Intenta navigator.clipboard primero; si rechaza, usa execCommand como fallback.
 * @param {string} text
 * @returns {Promise<void>}
 */
async function copyToClipboard(text) {
  if (navigator.clipboard?.writeText) {
    try { await navigator.clipboard.writeText(text); return; } catch (_) { /* fallback */ }
  }
  // Fallback: textarea temporal fuera de pantalla
  const ta = document.createElement('textarea');
  ta.value = text;
  ta.style.cssText = 'position:fixed;top:-9999px;left:-9999px;opacity:0';
  document.body.appendChild(ta);
  ta.select();
  try { document.execCommand('copy'); } finally { document.body.removeChild(ta); }
}

/**
 * Lanza el portal PSS de la ARS:
 * 1. Copia el payload al portapapeles.
 * 2. Abre el portal en una nueva pestaña.
 * 3. Muestra un toast de confirmación (o de error si el popup está bloqueado).
 *
 * @param {{ name: string, code?: string, portal_url?: string }} ars
 * @param {{ member?: string, patientDoc?: string, patientName?: string, serviceDate?: string, diagnosis?: string, procedureName?: string, simon?: string, cups?: string }} claim
 * @returns {Promise<boolean>} true si el portal se abrió con éxito
 */
export async function launchARSPortal(ars, claim = {}) {
  const { toast } = await import('../utils/ui.js');
  const url = resolvePortalUrl(ars);
  if (!url) {
    toast('Esta ARS no tiene portal configurado.', 'warn');
    return false;
  }
  const payload = buildPortalPayload(ars, claim);
  try { await copyToClipboard(payload); } catch (_) { /* continúa aunque falle el clipboard */ }
  const tab = window.open(url, '_blank', 'noopener,noreferrer');
  if (tab) {
    toast(`Datos copiados al portapapeles — Portal PSS ${ars.name} abierto`, 'ok');
    return true;
  }
  // Popup bloqueado: dar la URL al operador para abrir manualmente
  toast(`Popup bloqueado. Abra manualmente: ${url}`, 'warn');
  return false;
}
