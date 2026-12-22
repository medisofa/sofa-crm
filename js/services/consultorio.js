/** SOFA · Servicios del consultorio (Iteración 16): agenda, cobros privados, cuadre del día, tarifas privadas y "Mi práctica". */
import { sb } from '../supabase.js';

const must = ({ data, error }) => { if (error) throw error; return data; };
const rpc = async (fn, args) => must(await sb().rpc(fn, args));

const APPT_LIST_COLS = 'id, appointment_time, patient_name, patient_doc, member_number, phone, payer_type, ars_id, authorization_number, authorization_date, reason, status, service_line_id, eligibility_status, eligibility_source, eligibility_reference, modality, virtual_link, center_id, signed_at, ars(name)';
export async function listAppointments(providerId, date) {
  return must(await sb().from('appointments').select(APPT_LIST_COLS).eq('provider_id', providerId).eq('appointment_date', date)
    .order('appointment_time', { ascending: true, nullsFirst: false }).order('created_at'));
}
export async function getAppointmentForCapture(id) {
  const columns = 'id, provider_id, ars_id, appointment_date, patient_name, member_number, authorization_number, patient_doc, authorization_date';
  return must(await sb().from('appointments').select(columns).eq('id', id).maybeSingle());
}
export async function getAppointment(id) { return must(await sb().from('appointments').select('*, ars(name)').eq('id', id).maybeSingle()); }
export async function saveAppointment(v) {
  // 278 · save_appointment_modality = save_appointment + modalidad y enlace, en una sola operación
  return rpc('save_appointment_modality', { p_id: v.id || null, p_provider: v.provider, p_date: v.date, p_time: v.time || null, p_patient: v.patient, p_doc: v.doc || null,
    p_member: v.member || null, p_phone: v.phone || null, p_payer: v.payer, p_ars: v.payer === 'ars' ? v.ars : null, p_authorization: v.authorization || null,
    p_reason: v.reason || null, p_notes: v.notes || null, p_center: v.center || null, p_duration: v.duration ? Number(v.duration) : null,
    p_modality: v.modality || 'presencial', p_link: v.modality === 'virtual' ? (v.link || '').trim() || null : null });
}

/* 244 · Agenda por médico y centro (opciones B + C).
 * agenda_week   → { from, to, schedule[], appointments[], busy[] }: busy trae solo horas (sin paciente ni centro) de lo que quien mira no puede ver.
 * reception_day → { center, date, providers[{ id, full_name, specialty, schedule[], appointments[], busy[] }] }: solo médicos de la organización del centro.
 * my_agenda_scopes → { centers_by_provider: { [providerId]: [{ id, name, is_primary }] }, reception: [{ id, name }] } */
/** @param {string} providerId @param {string|null} centerId null = todos los centros @param {string} fromIso @param {number} [days] */
export async function agendaWeek(providerId, centerId, fromIso, days = 7) { return rpc('agenda_week', { p_provider: providerId, p_center: centerId || null, p_from: fromIso, p_days: days }); }
/** @param {string} centerId @param {string} dateIso */
export async function receptionDay(centerId, dateIso) { return rpc('reception_day', { p_center: centerId, p_date: dateIso }); }
export async function myAgendaScopes() { return rpc('my_agenda_scopes', {}); }
/** @param {string} providerId @param {string} centerId @param {{weekday:number,start:string,end:string,slot_min:number}[]} rows */
export async function setProviderSchedule(providerId, centerId, rows) { await rpc('provider_schedule_set', { p_provider: providerId, p_center: centerId, p_rows: rows }); return true; }
export async function setAssistantCenter(userId, providerId, centerId) { await rpc('set_assistant_center', { p_user: userId, p_provider: providerId, p_center: centerId || null }); return true; }
export async function setReceptionScope(userId, centerId, active, canBook = true) { await rpc('reception_scope_set', { p_user: userId, p_center: centerId, p_active: active, p_can_book: canBook }); return true; }
export async function receptionStaff(centerId) { return rpc('reception_staff', { p_center: centerId }); }

/* 260 · Calendario del médico (iCal). El token se devuelve UNA sola vez al crearlo; la base solo guarda su hash. */
export const CALENDAR_FEED_URL = 'https://bpwjhgpzhzhiocoxrvzq.supabase.co/functions/v1/calendario-medico';
/** @returns {Promise<{active:boolean, created_at:string|null, last_access_at:string|null, access_count:number}>} */
export async function calendarFeedStatus(providerId) { return rpc('calendar_feed_status', { p_provider: providerId }); }
/** Crea un enlace nuevo (el anterior deja de funcionar). @returns {Promise<string>} token de 64 caracteres */
export async function calendarFeedCreate(providerId) { return rpc('calendar_feed_create', { p_provider: providerId }); }
export async function calendarFeedRevoke(providerId) { await rpc('calendar_feed_revoke', { p_provider: providerId }); return true; }
export async function setAppointmentStatus(id, status, note = null) { await rpc('set_appointment_status', { p_id: id, p_status: status, p_note: note }); return true; }
export async function callAppointmentIn(id, room) { await rpc('call_appointment_in', { p_id: id, p_room: room }); return true; }
export async function flowBoard(orgId, dateIso) { return rpc('flow_board', { p_org: orgId, p_date: dateIso }); }
export async function linkAppointmentClaim(appointmentId, lineId) { await rpc('link_appointment_claim', { p_appointment: appointmentId, p_line: lineId }); return true; }

const CHARGE_COLS = 'id, charge_date, collected_on, folio, patient_name, amount, service_name, discount, discount_reason, payment_method, reference, status';
export async function listPrivateCharges(providerId, date) {
  return must(await sb().from('private_charges').select(CHARGE_COLS).eq('provider_id', providerId).or(`charge_date.eq.${date},collected_on.eq.${date}`).order('created_at'));
}
export async function pendingPrivateCharges(providerId) {
  return must(await sb().from('private_charges').select(CHARGE_COLS).eq('provider_id', providerId).eq('status', 'pendiente').order('charge_date'));
}
export async function registerPrivateCharge(v) {
  return rpc('register_private_charge', { p_provider: v.provider, p_date: v.date, p_patient: v.patient, p_doc: v.doc || null, p_procedure: v.procedure, p_quantity: v.quantity || 1,
    p_method: v.method, p_reference: v.reference || null, p_discount: Number(v.discount || 0), p_discount_reason: v.discountReason || null, p_appointment: v.appointment || null });
}
export async function collectPrivateCharge(id, method, reference) { await rpc('collect_private_charge', { p_id: id, p_method: method, p_reference: reference || null }); return true; }
export async function voidPrivateCharge(id, reason) { await rpc('void_private_charge', { p_id: id, p_reason: reason }); return true; }

export async function daySummary(providerId, date) { return rpc('day_summary', { p_provider: providerId, p_date: date }); }
export async function closeDay(providerId, date, counted, notes) { return rpc('close_day', { p_provider: providerId, p_date: date, p_counted: counted, p_notes: notes || null }); }
export async function reopenDay(closingId, reason) { await rpc('reopen_day', { p_closing: closingId, p_reason: reason }); return true; }

export async function listPrivateTariffs(providerId) {
  return must(await sb().from('private_tariffs').select('id, provider_id, procedure_id, amount, valid_during, status, notes, created_at, procedures(internal_code, description)')
    .eq('provider_id', providerId).order('created_at', { ascending: false }));
}
export async function createPrivateTariff(v) {
  return rpc('create_private_tariff', { p_provider: v.provider, p_procedure: v.procedure, p_amount: Number(v.amount), p_valid_from: v.from, p_notes: v.notes || null });
}
/** Servicios con tarifa privada vigente hoy (para el cobro) */
export async function privateServices(providerId, date) {
  const rows = must(await sb().from('private_tariffs').select('procedure_id, amount, valid_during, status, procedures(internal_code, description)')
    .eq('provider_id', providerId).eq('status', 'vigente'));
  return rows.filter((t) => inRange(t.valid_during, date)).map((t) => ({ procedure_id: t.procedure_id, amount: Number(t.amount), name: t.procedures?.description || t.procedures?.internal_code }));
}
/** daterange de PostgREST: "[2026-09-01,)" o "[2026-09-01,2026-10-01)" */
export function inRange(range, date) {
  const m = /^[[(]([^,]*),([^\])]*)[\])]$/.exec(range || ''); if (!m) return false;
  return (!m[1] || m[1] <= date) && (!m[2] || date < m[2]);
}
export async function practiceDashboard(providerId) { return rpc('practice_dashboard', { p_provider: providerId }); }

// ---- 1.7 · B1 copagos con comprobante · B2 elegibilidad y fecha de autorización
export async function registerCopay(appointmentId, type, amount, method, reference, note) {
  return rpc('register_copay', { p_appointment: appointmentId, p_type: type, p_amount: Number(amount), p_method: method, p_reference: reference || null, p_note: note || null });
}
export async function receiptDocument(chargeId) { return rpc('receipt_document', { p_charge: chargeId }); }
export async function setEligibility(appointmentId, status, source, reference, authorizationDate) {
  await rpc('set_eligibility', { p_appointment: appointmentId, p_status: status, p_source: source, p_reference: reference, p_authorization_date: authorizationDate || null }); return true;
}
export async function setClaimAuthorizationDate(lineId, date) { await rpc('set_claim_authorization_date', { p_line: lineId, p_date: date }); return true; }

/* 5.54 · Motor de "hold" (reserva temporal) para la Agenda.
 * Evita que dos usuarios tomen el mismo cupo a la vez: la UI reserva el slot con
 * holdAppointmentSlot(), el backend bloquea la fila con SELECT FOR UPDATE SKIP
 * LOCKED y deja la cita en status='held' con un TTL corto; luego la UI pide los
 * datos del paciente y confirma con confirmHeldAppointment() o libera con
 * releaseHeldSlot() si el usuario cancela. Un cron barre los holds que expiren. */
/** @param {{provider:string, center?:string|null, date:string, time:string, duration?:number, patient_name?:string|null, patient_doc?:string|null, phone?:string|null, payer?:string, ars?:string|null, ttl_seconds?:number}} v
 *  @returns {Promise<{hold_id:string, hold_until:string, hold_status:'held'}>} */
export async function holdAppointmentSlot(v) {
  const rows = await rpc('hold_appointment_slot', {
    p_provider: v.provider, p_center: v.center || null,
    p_date: v.date, p_time: v.time,
    p_duration_min: Number(v.duration || 30),
    p_patient_name: v.patient_name || null, p_patient_doc: v.patient_doc || null, p_phone: v.phone || null,
    p_payer: v.payer || 'ars', p_ars: v.payer === 'ars' ? (v.ars || null) : null,
    p_ttl_seconds: Number(v.ttl_seconds || 900)
  });
  return Array.isArray(rows) ? rows[0] : rows;
}
/** @param {string} holdId
 *  @param {{patient_name?:string, patient_doc?:string, phone?:string, authorization?:string, reason?:string}} [extra] */
export async function confirmHeldAppointment(holdId, extra = {}) {
  await rpc('confirm_held_appointment', {
    p_hold_id: holdId,
    p_patient_name: extra.patient_name || null, p_patient_doc: extra.patient_doc || null,
    p_phone: extra.phone || null, p_authorization: extra.authorization || null, p_reason: extra.reason || null
  });
  return true;
}
/** El dueño del hold lo libera si cierra el diálogo sin confirmar.
 *  @param {string} holdId */
export async function releaseHeldSlot(holdId) { await rpc('release_held_slot', { p_hold_id: holdId }); return true; }

/* 5.55 · HCE: firma médico-legal del encuentro.
 * El SHA SIEMPRE se calcula server-side a partir de (appointment_id, user_id,
 * timestamp, clinical_json); el cliente nunca lo aporta. Una vez firmado,
 * clinical_json/signature_sha/signed_at quedan inmutables (trigger de BD).
 * La facturación la encadena capture_claim (ya existente), por separado. */
const ENCOUNTER_FEED_COLS = 'appointment_id, patient_display, patient_doc, ars_name, appointment_date, appointment_time, modality, appointment_status, signed_at, is_signed, clinical_json, service_line_id, claim_status, claim_folio, line_amount_dop, original_encounter_id, addendum_reason';
/** @param {string} patientId @returns {Promise<any[]>} feed ordenado por fecha desc */
export async function encounterFeedByPatient(patientId) {
  return must(await sb().from('v_encounter_feed').select(ENCOUNTER_FEED_COLS)
    .eq('patient_id', patientId).order('appointment_date', { ascending: false }).order('appointment_time', { ascending: false, nullsFirst: false }));
}
/** Firma el encuentro con el SOAP ya validado en UI. Idempotente si ya está firmado.
 *  Solo firma: no encola reclamación. Útil si la UI solo necesita marcar la
 *  cadena de custodia (p. ej. consulta privada o seguimiento sin procedimiento).
 *  @param {string} appointmentId
 *  @param {{subjective?:string, objective?:string, assessment?:string, plan?:string, diagnoses?:string[]}} clinicalSoap
 *  @returns {Promise<{appointment_id:string, signed_at:string, signature_sha:string}>} */
export async function signEncounter(appointmentId, clinicalSoap) {
  const rows = await rpc('sign_encounter', { p_appointment: appointmentId, p_clinical: clinicalSoap });
  return Array.isArray(rows) ? rows[0] : rows;
}

/** 5.58 · Firma + encola reclamación en una sola transacción.
 *  Si clinicalSoap.procedures viene con [{procedure_id, quantity?, amount?, notes?}, ...],
 *  por cada uno se llama capture_claim y la primera línea se liga a la cita.
 *  Si no viene o está vacío, solo firma (resultado.queued=false, reason='no_procedures').
 *  Si la cita ya tiene service_line_id, solo devuelve el estado (reason='already_queued').
 *  @param {string} appointmentId
 *  @param {{subjective?:string, objective?:string, assessment?:string, plan?:string, diagnoses?:string[], procedures?:{procedure_id:string, quantity?:number, amount?:number, notes?:string}[]}} clinicalSoap
 *  @returns {Promise<{appointment_id:string, signed_at:string, signature_sha:string, service_line_id:string|null, queued:boolean, reason?:string, procedures_queued?:number}>} */
export async function signEncounterAndQueue(appointmentId, clinicalSoap, idempotencyKey = null) {
  // 5.64 · Etapa 3 · idempotencyKey (UUID por diálogo) dedupe en servidor por (operation, key, org). SQLSTATE P0IDM si se repite.
  return rpc('sign_encounter_and_queue', { p_appointment: appointmentId, p_clinical: clinicalSoap, p_idempotency_key: idempotencyKey });
}

/** 5.59 · Addendum médico-legal sobre un encuentro firmado.
 *  Crea un encuentro NUEVO ligado al original, firmado en el acto. Motivo obligatorio (≥10 chars).
 *  @param {string} originalAppointmentId
 *  @param {{subjective?:string, objective?:string, assessment?:string, plan?:string, diagnoses?:string[]}} clinicalSoap
 *  @param {string} reason
 *  @returns {Promise<{addendum_id:string, original_encounter_id:string, signed_at:string, signature_sha:string}>} */
export async function appendToSignedEncounter(originalAppointmentId, clinicalSoap, reason, idempotencyKey = null) {
  // 5.64 · Etapa 3 · idempotencyKey (UUID por diálogo). SQLSTATE P0IDM si se repite.
  return rpc('append_to_signed_encounter', { p_original: originalAppointmentId, p_clinical: clinicalSoap, p_reason: reason, p_idempotency_key: idempotencyKey });
}

/** 5.64 · Etapa 3 · Autocomplete CIE-10 contra `cie10_catalog`.
 *  - Con `procedureId`: sugiere códigos según las reglas (`cie10_suggestion_rules`) para ese procedimiento.
 *  - Con `query` (≥2 chars): busca por código, title_es o title_en en el catálogo.
 *  @param {{procedureId?:string, query?:string, limit?:number}} v
 *  @returns {Promise<{code:string, title_es:string, title_en:string, confidence:string, rationale:string, matched_by:string, simon:string|null, cups:string|null}[]>} */
export async function cie10Suggest(v = {}) {
  return rpc('cie10_suggest', { p_procedure: v.procedureId || null, p_query: v.query || null, p_limit: v.limit || 12 });
}

/** 5.63 · Etapa 2 · Pre-validación administrativa al agendar. No bloquea: retorna issues
 *  severity='warn' para que la UI los muestre y el usuario decida si procede. Los únicos
 *  fallos duros son 42501 (sin acceso a la org o prestador fuera de la org) y 22023
 *  (ARS no encontrada). No cubre la elegibilidad del paciente: esa sigue en el motor de
 *  verificación del día siguiente (`#/verificacion`).
 *  @param {{org:string, provider:string, ars:string, date:string, procedure?:string, requiresAuthorization?:boolean, authorization?:string}} v
 *  @returns {Promise<{checked_at:string, issues:{code:string,severity:string,message:string}[], issue_count:number, has_blocking:boolean}>} */
export async function prevalidateArsBooking(v) {
  return rpc('prevalidate_ars_booking', {
    p_org: v.org, p_provider: v.provider, p_ars: v.ars, p_date: v.date,
    p_procedure: v.procedure || null,
    p_requires_authorization: !!v.requiresAuthorization,
    p_authorization_number: v.authorization || null
  });
}

/** 5.66 · Etapa 3 Fase B.1 · Referencia SIMON por línea de servicio.
 *  SIMON es un código del catálogo (nomenclador oficial de SISALRIL), no un canal de reporte.
 *
 *  Dos capas SIMON por línea:
 *    - SIMON de la prestación: `service_lines.simon_code_snapshot` (poblado por capture_claim).
 *    - SIMON del prestador: provider_ars_codes.code para el par (provider, ars) específico
 *      de esa línea. Sin él, la ARS glosa la reclamación automáticamente. Este chequeo lo
 *      hacemos en 3 queries del cliente para evitar una migración nueva.
 *
 *  @param {{dateFrom?:string, dateTo?:string, arsId?:string, centerId?:string, onlyWithSimon?:boolean, onlyAtRisk?:boolean, limit?:number}} [v] */
const SIMON_REF_COLS = 'id, service_date, patient_name, member_number, authorization_number, claim_folio, claim_status, simon_code_snapshot, cups_code_snapshot, service_name_snapshot, amount, quantity, submission_id, procedure_id, procedures(description, internal_code, service_type_code), submissions:submission_id(ars_id, ars(name))';
export async function listSimonReference(v = {}) {
  // 1 · Líneas base
  let q = sb().from('service_lines').select(SIMON_REF_COLS).order('service_date', { ascending: false });
  if (v.dateFrom) q = q.gte('service_date', v.dateFrom);
  if (v.dateTo) q = q.lte('service_date', v.dateTo);
  if (v.centerId) q = q.eq('center_id', v.centerId);
  if (v.onlyWithSimon) q = q.not('simon_code_snapshot', 'is', null);
  q = q.limit(v.limit || 200);
  let rows = must(await q);
  if (v.arsId) rows = rows.filter(r => r.submissions?.ars_id === v.arsId);
  if (!rows.length) return [];

  // 2 · appointments → provider_id por línea. Una línea puede no tener cita (captura directa).
  const lineIds = rows.map(r => r.id);
  const { data: appts } = await sb()
    .from('appointments')
    .select('service_line_id, provider_id, providers:provider_id(full_name, exequatur)')
    .in('service_line_id', lineIds);
  const byLine = new Map();
  for (const a of (appts || [])) if (a.service_line_id) byLine.set(a.service_line_id, a);

  // 3 · provider_ars_codes para los pares (provider_id, ars_id) involucrados.
  //     Sólo nos interesa el status='codificado' (vigente). Cualquier otro status = riesgo de glosa.
  const pairs = new Set();
  const providerIds = new Set();
  const arsIds = new Set();
  for (const r of rows) {
    const a = byLine.get(r.id);
    const ars = r.submissions?.ars_id;
    if (a?.provider_id && ars) {
      pairs.add(`${a.provider_id}|${ars}`);
      providerIds.add(a.provider_id);
      arsIds.add(ars);
    }
  }
  let codesByPair = new Map();
  if (providerIds.size && arsIds.size) {
    const { data: codes } = await sb()
      .from('provider_ars_codes')
      .select('provider_id, ars_id, code, status')
      .in('provider_id', [...providerIds])
      .in('ars_id', [...arsIds]);
    for (const c of (codes || [])) codesByPair.set(`${c.provider_id}|${c.ars_id}`, c);
  }

  // Materializar en cada fila el enriquecimiento. will_glose=true cuando el médico
  // NO tiene código SIMON vigente con esa ARS; la reclamación saldría al vacío.
  const enriched = rows.map(r => {
    const appt = byLine.get(r.id);
    const ars = r.submissions?.ars_id;
    const pair = appt?.provider_id && ars ? `${appt.provider_id}|${ars}` : null;
    const code = pair ? codesByPair.get(pair) : null;
    const willGlose = !!appt?.provider_id && !!ars && (!code || code.status !== 'codificado' || !code.code);
    return {
      ...r,
      provider_id: appt?.provider_id || null,
      provider_name: appt?.providers?.full_name || null,
      provider_exequatur: appt?.providers?.exequatur || null,
      provider_simon_code: code?.code || null,
      provider_ars_status: code?.status || (appt?.provider_id && ars ? 'sin_codigo' : null),
      will_glose: willGlose
    };
  });
  return v.onlyAtRisk ? enriched.filter(r => r.will_glose) : enriched;
}

/** 5.59 · Familia de un encuentro: original + addendums, cronológicamente. */
const ENCOUNTER_FAMILY_COLS = 'root_id, appointment_id, signed_at, is_signed, clinical_json, addendum_reason, is_addendum, status';
export async function encounterFamily(rootOrAddendumId) {
  const info = await must(await sb().from('v_encounter_family').select('root_id').eq('appointment_id', rootOrAddendumId).maybeSingle());
  const rootId = info?.root_id || rootOrAddendumId;
  return must(await sb().from('v_encounter_family').select(ENCOUNTER_FAMILY_COLS)
    .eq('root_id', rootId).order('signed_at', { ascending: true }));
}
