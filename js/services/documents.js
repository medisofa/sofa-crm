/**
 * SOFA · Expediente digital en Supabase Storage (bucket privado).
 * Ruta obligatoria: {organization_id}/{submission_id}/{uuid}-{archivo}
 * Los archivos se abren con URLs firmadas de 5 minutos; nunca con enlaces públicos.
 */
import { sb } from '../supabase.js';
const BUCKET = 'claim-documents';
const SHORT_TTL_BUCKETS = new Set(['clinical-records', 'habilitation-documents']);
export const ALLOWED_TYPES = ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'];
export const MAX_BYTES = 10 * 1024 * 1024;
const must = ({ data, error }) => { if (error) throw error; return data; };

export function safeName(name) {
  const base = String(name || 'documento').normalize('NFD').replace(/[\u0300-\u036f]/g, '');
  return base.replace(/[^A-Za-z0-9._-]+/g, '-').replace(/-+/g, '-').replace(/^-|-$/g, '').slice(-80) || 'documento';
}

/** Reduce fotos grandes del teléfono (máx. 1800 px, JPEG 82%) antes de subirlas */
export async function compressImage(file) {
  if (!/^image\/(jpeg|png|webp)$/.test(file.type) || file.size <= 1.5 * 1024 * 1024) return file;
  try {
    const bmp = await createImageBitmap(file);
    const scale = Math.min(1, 1800 / Math.max(bmp.width, bmp.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.round(bmp.width * scale); canvas.height = Math.round(bmp.height * scale);
    canvas.getContext('2d').drawImage(bmp, 0, 0, canvas.width, canvas.height);
    const blob = await new Promise((res) => canvas.toBlob(res, 'image/jpeg', 0.82));
    if (!blob || blob.size >= file.size) return file;
    return new File([blob], file.name.replace(/\.(png|webp|jpe?g)$/i, '') + '.jpg', { type: 'image/jpeg' });
  } catch { return file; }
}

/** Revisa tipo y tamaño; devuelve el texto del problema o null */
export function fileProblem(file) {
  if (!file) return 'Selecciona un archivo.';
  if (!ALLOWED_TYPES.includes(file.type)) return 'Solo se aceptan PDF, JPG, PNG o WEBP.';
  if (file.size > MAX_BYTES) return 'El archivo supera 10 MB.';
  return null;
}

export async function uploadDocument({ orgId, submissionId, lineId = null, docType = null, file, entityType = 'submission', entityId = null, bucket = BUCKET }) {
  const ready = await compressImage(file);
  const prob = fileProblem(ready); if (prob) throw new Error(prob);
  const eid = entityId || submissionId;
  const path = `${orgId}/${eid}/${crypto.randomUUID()}-${safeName(ready.name)}`;
  const up = await sb().storage.from(bucket).upload(path, ready, { contentType: ready.type, upsert: false, cacheControl: '3600' });
  if (up.error) throw up.error;
  const { data, error } = await sb().from('documents').insert({
    organization_id: orgId, entity_type: entityType, entity_id: eid, service_line_id: lineId || null,
    document_type_code: docType || null, bucket, storage_path: path, file_name: ready.name, mime_type: ready.type, size_bytes: ready.size
  }).select('id').single();
  if (error) {
    // 5.68.5 · El DB insert falló tras un upload exitoso. Intentamos limpiar
    // el objeto de Storage para evitar orphans; si el cleanup falla, lo
    // registramos en consola (igual que el fix de habilitation-case.js §3.2.6)
    // para dejar rastro de auditoría en vez de tragarlo silenciosamente.
    await sb().storage.from(bucket).remove([path])
      .catch((e) => console.warn('[documents] storage orphan tras insert fallido, path:', path, e));
    throw error;
  }
  return data;
}

export async function listDocuments({ submissionId = null, entityType = null, entityId = null, type = '', limit = 200 } = {}) {
  let q = sb().from('documents').select('id, organization_id, entity_type, entity_id, service_line_id, document_type_code, storage_path, bucket, file_name, mime_type, size_bytes, uploaded_at, uploaded_by, document_types(name)');
  if (submissionId) q = q.eq('entity_type', 'submission').eq('entity_id', submissionId);
  if (entityType && entityId) q = q.eq('entity_type', entityType).eq('entity_id', entityId);
  if (type) q = q.eq('document_type_code', type);
  return must(await q.order('uploaded_at', { ascending: false }).limit(limit));
}

/**
 * Firma URLs para un lote de documentos. Útil para embeber evidencias en un dossier
 * imprimible donde la ventana se abre una sola vez y todas las imágenes cargan desde
 * enlaces temporales. TTL por defecto 10 minutos (el inspector revisa, imprime y guarda).
 * Devuelve un mapa { docId: signedUrl } — los documentos sin ruta o con error se omiten.
 */
export async function signedUrlsFor(docs, ttlSeconds = 600) {
  if (!Array.isArray(docs) || !docs.length) return {};
  const client = sb();
  const entries = await Promise.all(docs.map(async (d) => {
    if (!d?.id || !d?.storage_path) return null;
    try {
      const { data, error } = await client.storage.from(d.bucket || BUCKET).createSignedUrl(d.storage_path, ttlSeconds);
      if (error || !data?.signedUrl) return null;
      return [d.id, data.signedUrl];
    } catch { return null; }
  }));
  return Object.fromEntries(entries.filter(Boolean));
}

/** Abre el documento con una URL firmada de 5 minutos */
export async function openDocument(doc) {
  if (!doc?.storage_path) throw new Error('El documento no tiene ruta de almacenamiento registrada. Solicita una revisión del expediente.');
  const win = window.open('', '_blank');
  const ttl = SHORT_TTL_BUCKETS.has(doc.bucket) ? 60 : 300;
  const { data, error } = await sb().storage.from(doc.bucket || BUCKET).createSignedUrl(doc.storage_path, ttl);
  if (error || !data?.signedUrl) {
    win?.close();
    const message = String(error?.message || '');
    if (/object not found|not found|404/i.test(message)) {
      throw new Error('El archivo no se encuentra en el almacenamiento. El registro del documento sigue intacto; solicita al administrador verificar su ruta y recuperar el archivo.');
    }
    throw error || new Error('No se pudo generar el enlace del documento.');
  }
  if (win) { win.opener = null; win.location.href = data.signedUrl; return null; }
  return data.signedUrl; // el navegador bloqueó la ventana: se muestra el enlace
}

export async function deleteDocument(doc) {
  const { error } = await sb().from('documents').delete().eq('id', doc.id);
  if (error) throw error;
  // 5.68.5 · DB delete OK pero el Storage remove puede fallar (RLS, 500, red).
  // Dejar rastro en consola para auditoría de orphans en el bucket, sin
  // bloquear al usuario que ya no ve el documento en la lista.
  await sb().storage.from(doc.bucket || BUCKET).remove([doc.storage_path])
    .catch((e) => console.warn('[documents] storage orphan tras delete, path:', doc.storage_path, e));
}
export const sizeLabel = (b) => (b >= 1048576 ? `${(b / 1048576).toFixed(1)} MB` : `${Math.max(1, Math.round(b / 1024))} KB`);


/** Revisión SOFA de documentos A–E */
export async function listClientDocumentReviews(orgId) {
  return must(await sb().from('client_document_reviews')
    .select('document_id, organization_id, status, notes, reviewed_by, reviewed_at, updated_at')
    .eq('organization_id', orgId)
    .order('updated_at', { ascending: false }));
}
export async function reviewClientDocument(documentId, status, notes = '') {
  return must(await sb().rpc('review_client_document', {
    p_document: documentId,
    p_status: status,
    p_notes: notes || null
  }));
}


/** Documento D por ARS */
export async function clientDocumentArsOptions(orgId) {
  return must(await sb().rpc('client_document_ars_options', { p_org: orgId }));
}
export async function listClientDocumentArs(orgId) {
  return must(await sb().from('client_document_ars')
    .select('document_id, organization_id, ars_id, created_at, ars(name)')
    .eq('organization_id', orgId)
    .order('created_at', { ascending: false }));
}
export async function linkClientDocumentArs(documentId, arsId) {
  return must(await sb().rpc('link_client_document_ars', {
    p_document: documentId,
    p_ars: arsId
  }));
}
