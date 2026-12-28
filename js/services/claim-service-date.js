/** Actualización limitada a la fecha. El servidor aplica los permisos de service_lines. */
import { sb } from '../supabase.js';

export async function changeServiceDate(line, next) {
  let query = sb().from('service_lines').update({ service_date: next })
    .eq('id', line.id).eq('submission_id', line.submission_id)
    .eq('claim_status', line.claim_status).eq('service_date', line.service_date);
  if (line.updated_at) query = query.eq('updated_at', line.updated_at);
  const { data, error } = await query.select('id,service_date').maybeSingle();
  if (error) throw error;
  if (!data || data.id !== line.id || data.service_date !== next) {
    throw new Error('No se confirmó la corrección. Actualiza la ficha y comprueba el estado y los permisos.');
  }
}
