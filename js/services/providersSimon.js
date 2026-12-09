/** SOFA · 5.67 · Etapa 4 · Gestión de códigos SIMON del prestador por ARS.
 *
 *  Tabla: public.provider_ars_codes (unique (provider_id, ars_id)).
 *  Status: sin_codigo | en_preparacion | solicitado | pendiente_respuesta |
 *          codificado | rechazado.
 *
 *  RLS ya instalada en producción:
 *   - SELECT: miembros de la org (app.visible_org_ids()).
 *   - INSERT/UPDATE: super_admin, admin, billing (de la misma org).
 *   - Cliente limitado: solo sus propios proveedores.
 */
import { sb } from '../supabase.js';
const must = ({ data, error }) => { if (error) throw error; return data; };

const LIST_COLS = 'id, organization_id, provider_id, ars_id, code, status, request_number, requested_on, granted_on, status_changed_at, rejection_reason, notes, last_reminder_at, updated_at, providers:provider_id(full_name, exequatur, provider_type, is_active), ars:ars_id(name)';

/**
 * Lista pares (prestador × ARS) con enriquecimiento de nombres.
 * @param {{providerId?:string, arsId?:string, status?:string, onlyMissing?:boolean, search?:string, limit?:number}} v
 */
export async function listProviderArsCodes(v = {}) {
  let q = sb().from('provider_ars_codes').select(LIST_COLS).order('updated_at', { ascending: false }).limit(v.limit || 1000);
  if (v.providerId) q = q.eq('provider_id', v.providerId);
  if (v.arsId) q = q.eq('ars_id', v.arsId);
  if (v.status) q = q.eq('status', v.status);
  if (v.onlyMissing) q = q.neq('status', 'codificado');
  const rows = must(await q);
  if (!v.search) return rows;
  const needle = String(v.search).toLowerCase();
  return rows.filter(r =>
    (r.providers?.full_name || '').toLowerCase().includes(needle) ||
    (r.ars?.name || '').toLowerCase().includes(needle) ||
    (r.code || '').toLowerCase().includes(needle) ||
    (r.request_number || '').toLowerCase().includes(needle)
  );
}

/**
 * UPSERT por (provider_id, ars_id). Sanea campos opcionales y deja que el
 * trigger de la tabla actualice `status_changed_at` cuando cambia el status.
 * @param {{organization_id:string, provider_id:string, ars_id:string, code?:string, status:string, request_number?:string, requested_on?:string, granted_on?:string, rejection_reason?:string, notes?:string}} payload
 */
export async function upsertProviderArsCode(payload) {
  const row = {
    organization_id: payload.organization_id,
    provider_id: payload.provider_id,
    ars_id: payload.ars_id,
    code: payload.code?.trim() || null,
    status: payload.status,
    request_number: payload.request_number?.trim() || null,
    requested_on: payload.requested_on || null,
    granted_on: payload.granted_on || null,
    rejection_reason: payload.rejection_reason?.trim() || null,
    notes: payload.notes?.trim() || null
  };
  // Regla de negocio: 'codificado' exige código no vacío.
  if (row.status === 'codificado' && !row.code) {
    throw new Error('Para marcar como codificado debe capturar el código SIMON asignado.');
  }
  return must(await sb()
    .from('provider_ars_codes')
    .upsert(row, { onConflict: 'provider_id,ars_id' })
    .select(LIST_COLS)
    .single()
  );
}

/** Marca una fila como "recordatorio enviado" (last_reminder_at = now). */
export async function markReminderSent(id) {
  return must(await sb()
    .from('provider_ars_codes')
    .update({ last_reminder_at: new Date().toISOString() })
    .eq('id', id)
    .select('id, last_reminder_at')
    .single()
  );
}
