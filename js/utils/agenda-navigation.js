/** Activación explícita para una entrega futura; por defecto conserva la interfaz anterior. */
export const AGENDA_WORKSPACE_ENABLED = false;

import { html } from './dom.js';
import { canSee, canOpen } from './permissions.js';

const VIEWS = [
  ['agenda', 'Día'], ['agenda-semana', 'Semana'],
  ['recepcion', 'Recepción'], ['flujo-pacientes', 'Sala de espera']
];

export function agendaNavigation(role, current, enabled = AGENDA_WORKSPACE_ENABLED) {
  if (!enabled) return html``;
  const views = VIEWS.filter(([route]) => canSee(route, role) && canOpen(`#/${route}`, role));
  if (!views.length) return html``;
  return html`<nav class="agenda-navigation" aria-label="Vistas de agenda">${views.map(([route, label]) => html`<a class="btn" href="#/${route}" aria-current="${route === current ? 'page' : 'false'}">${label}</a>`)}</nav>`;
}
