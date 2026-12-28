import { html } from '../utils/dom.js';
import { date, todayISO } from '../utils/formatters.js';
import { claimStatus, subStatus } from '../utils/constants.js';
import { fieldError, formDialog, confirmDialog } from '../utils/ui.js';
import { viewAsState } from '../utils/view-as-state.js';
import { getLine, getSubmission, checkDuplicate, lookupTariff } from '../services/submissions.js';
import { changeServiceDate } from '../services/claim-service-date.js';

export function serviceDateDialog({ claim, sub, editable, stillAllowed }) {
  const month = sub?.period?.slice(0, 7);
  const current = claim.service_date;
  const direct = Boolean(editable && month && current && !sub.submitted_on);
  const reason = !sub ? 'No se pudo comprobar el lote.' :
    `Reclamación: ${claimStatus(claim.claim_status)[0]}. Lote: ${subStatus(sub.status)[0]}.`;
  return formDialog({
    title: direct ? 'Corregir fecha del servicio' : 'Revisar fecha del servicio',
    submitLabel: direct ? 'Revisar cambio' : 'Preparar solicitud',
    body: html`<p><b>${claim.folio}</b> · Fecha registrada: <b>${date(current)}</b></p>
      <p>Comprueba la fecha en el soporte de atención. La fecha de autorización es independiente.</p>
      ${direct ? '' : html`<p class="note warn">${reason} La edición directa no está habilitada. Puedes preparar una solicitud para el responsable de facturación.</p>`}
      <div class="field"><label for="serviceDateCorrection">Fecha correcta del servicio</label>
        <input type="date" name="next" id="serviceDateCorrection" required max="${todayISO()}"></div>
      <p class="note info" id="dateAction" aria-live="polite"></p>
      <div class="field" hidden id="dateDraft"><label for="dateRequest">Solicitud para copiar al canal interno autorizado</label>
        <textarea id="dateRequest" rows="6" readonly></textarea>
        <button type="button" class="btn" id="copyDateRequest">Copiar solicitud</button>
        <small id="dateCopyState" role="status"></small></div>`,
    onOpen(form) {
      const input = form.elements.next;
      const draft = form.querySelector('#dateRequest');
      const feedback = form.querySelector('#dateCopyState');
      form.querySelector('#copyDateRequest').addEventListener('click', async () => {
        try {
          await navigator.clipboard.writeText(draft.value);
          feedback.textContent = 'Solicitud copiada. Envíala por el canal interno autorizado.';
        } catch {
          draft.focus();
          draft.select();
          feedback.textContent = 'Copia el texto seleccionado manualmente.';
        }
      });
      const sync = () => {
        feedback.textContent = '';
        form.querySelector('#dateDraft').hidden = true;
        form.querySelector('#dateRequest').value = '';
        const outside = direct && input.value && input.value.slice(0, 7) !== month;
        form.querySelector('#dateAction').textContent = outside
          ? 'La fecha pertenece a otro período. Facturación debe revisar el lote antes de trasladar el servicio.'
          : direct ? 'Solo se cambiará la fecha del servicio. Antes de guardar podrás confirmar ambas fechas.'
            : 'El borrador incluye el folio y las fechas, sin nombre, cédula ni NSS.';
        form.querySelector('[type=submit]').textContent = direct && !outside ? 'Revisar cambio' : 'Preparar solicitud';
      };
      input.addEventListener('input', sync);
      sync();
    },
    async onSubmit({ next }, form) {
      const input = form.elements.next;
      if (!next || !input.validity.valid || next > todayISO() || next === current) {
        fieldError(input, next === current ? 'La fecha ya está registrada.' : 'Introduce una fecha válida que no sea futura.');
        input.focus();
        return false;
      }
      fieldError(input, '');
      if (!direct || next.slice(0, 7) !== month) {
        const draft = form.querySelector('#dateRequest');
        draft.value = `Solicito revisar la fecha del servicio de ${claim.folio}. Fecha registrada: ${date(current)}. Fecha propuesta: ${date(next)}. Motivo: error de digitación. Verificar contra el soporte y evaluar el impacto en el lote antes de corregir.`;
        form.querySelector('#dateDraft').hidden = false;
        form.querySelector('#dateAction').textContent = 'Borrador listo. No se ha enviado ni modificado la reclamación.';
        return false;
      }
      const ok = await confirmDialog('Confirmar fecha del servicio', html`<b>${claim.folio}</b><p>Fecha anterior: ${date(current)}</p><p>Nueva fecha: <b>${date(next)}</b></p>La autorización se conserva.`, 'Guardar fecha');
      if (!ok || !form.isConnected || input.value !== next) return false;
      const [line, lot] = await Promise.all([getLine(claim.id), getSubmission(sub.id)]);
      if (!line || !lot || lot.id !== sub.id || lot.period !== sub.period || lot.submitted_on ||
          line.id !== claim.id || line.submission_id !== lot.id || line.service_date !== current ||
          line.claim_status !== claim.claim_status || (claim.updated_at && line.updated_at !== claim.updated_at) || !stillAllowed(line, lot)) {
        throw new Error('La ficha cambió o quedó bloqueada. Actualiza antes de corregir.');
      }
      const tariff = day => lookupTariff(line.procedure_id, lot.ars_id, day, lot.provider_id, lot.plan_id);
      const [duplicates, before, after] = await Promise.all([
        checkDuplicate(lot.organization_id, lot.ars_id, line.member_number, next, line.procedure_id, line.authorization_number),
        tariff(current), tariff(next)
      ]);
      if (duplicates.some(d => d.service_line_id !== line.id)) throw new Error('Posible duplicado en la fecha propuesta. Revisa las reclamaciones antes de corregir.');
      if (Boolean(before) !== Boolean(after) || Number(before?.amount ?? 0) !== Number(after?.amount ?? 0)) {
        throw new Error('La tarifa cambia en esa fecha. Revisa el servicio y el monto con facturación antes de guardar.');
      }
      if (!form.isConnected || input.value !== next || viewAsState.active || !stillAllowed(line, lot)) return false;
      await changeServiceDate(line, next);
      return true;
    }
  });
}
