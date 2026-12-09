/**
 * SOFA · P3.B · Consentimiento para "Ver como"
 * ---------------------------------------------
 * Al entrar, cualquier persona con una solicitud pendiente del Súper Admin
 * ve este diálogo (bloqueante por solicitud): aprueba o rechaza. Hasta que no
 * conteste, la sesión queda pendiente y `app.view_as_user()` no la reconoce,
 * así que el Súper Admin no ve nada "como" ella.
 *
 * Se invoca en el arranque desde `js/app.js`. El enlace de la notificación
 * (`#/soporte-acceso/<id>`) también cae aquí: basta con recargar, porque este
 * módulo lista TODAS las solicitudes pendientes de la persona autenticada.
 */
import { html, render } from '../utils/dom.js';
import { friendlyError, toast } from '../utils/ui.js';
import { supportViewPendingForMe, supportViewApprove, supportViewDeny } from '../services/admin.js';

const ONE_MINUTE = 60 * 1000;

/** Muestra un diálogo por cada solicitud pendiente, en orden (más reciente primero). */
export async function showPendingSupportViewRequests() {
  let pending = [];
  try { pending = await supportViewPendingForMe(); } catch (e) { console.warn('support_view_pending_for_me', e); return; }
  if (!Array.isArray(pending) || !pending.length) return;
  for (const req of pending) { await showOneRequest(req); }
}

function showOneRequest(req) {
  return new Promise((resolve) => {
    const d = document.createElement('dialog');
    d.className = 'dlg';
    const title = 'Solicitud de acceso de soporte';
    const remainingMin = Math.max(1, Math.round((new Date(req.expires_at).getTime() - Date.now()) / ONE_MINUTE));
    render(d, html`<div class="dh">${title}</div>
      <div class="db">
        <p><strong>${req.actor_name || 'Personal de SOFA'}</strong> solicita ver tu cuenta en <strong>${req.target_org_name || 'tu consultorio'}</strong>.</p>
        <p class="muted">Vence en aproximadamente ${remainingMin} min si no respondes.</p>
        <div class="field"><label>Motivo que envió</label>
          <div class="note">${req.request_reason || 'Sin motivo indicado.'}</div></div>
        <div class="field" id="svc-deny-wrap" hidden>
          <label for="svc-deny">Motivo del rechazo (opcional)</label>
          <textarea id="svc-deny" rows="2" placeholder="Si quieres, explica por qué rechazas"></textarea></div>
        <div class="fd-msg" aria-live="assertive"></div>
      </div>
      <div class="df">
        <button class="btn" data-action="deny-open">Rechazar</button>
        <button class="btn danger" data-action="deny-confirm" hidden>Confirmar rechazo</button>
        <button class="btn primary" data-action="approve">Aprobar acceso por 30 min</button>
      </div>`);
    document.body.appendChild(d);
    d.showModal();

    const msg = d.querySelector('.fd-msg');
    const denyWrap = d.querySelector('#svc-deny-wrap');
    const denyOpen = d.querySelector('[data-action="deny-open"]');
    const denyConfirm = d.querySelector('[data-action="deny-confirm"]');
    const approve = d.querySelector('[data-action="approve"]');

    denyOpen.addEventListener('click', () => {
      denyWrap.hidden = false;
      denyOpen.hidden = true;
      denyConfirm.hidden = false;
      d.querySelector('#svc-deny').focus();
    });

    approve.addEventListener('click', async () => {
      try {
        approve.disabled = true; denyOpen.disabled = true; denyConfirm.disabled = true;
        await supportViewApprove(req.id);
        toast('Solicitud aprobada. El personal de SOFA puede ver tu cuenta por 30 min.', 'ok');
        d.close('ok');
      } catch (e) { render(msg, html`<div class="note bad" role="alert">${friendlyError(e)}</div>`); approve.disabled = false; denyOpen.disabled = false; denyConfirm.disabled = false; }
    });

    denyConfirm.addEventListener('click', async () => {
      const reason = d.querySelector('#svc-deny').value || '';
      try {
        approve.disabled = true; denyOpen.disabled = true; denyConfirm.disabled = true;
        await supportViewDeny(req.id, reason);
        toast('Solicitud rechazada.', 'ok');
        d.close('deny');
      } catch (e) { render(msg, html`<div class="note bad" role="alert">${friendlyError(e)}</div>`); approve.disabled = false; denyOpen.disabled = false; denyConfirm.disabled = false; }
    });

    d.addEventListener('close', () => { d.remove(); resolve(); });
  });
}
