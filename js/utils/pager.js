/** SOFA · Paginador de listas.
 *
 * Extraído de `js/modules/clients.js` para romper la dependencia transversal
 * en la que módulos de dominios ortogonales (habilitación, market, fees, …)
 * importaban un helper de presentación desde el módulo de Clientes PSS.
 *
 * Mantiene la firma histórica `pager(count, page, size = CONFIG.PAGE_SIZE)`
 * y el defensive fallback por si `js/config.js` no define `PAGE_SIZE`
 * (introducido en 4.7.0; antes daba «página 1 de NaN»).
 */
import { html } from './dom.js';
import { num } from './formatters.js';
import { CONFIG } from '../config.js';

export function pager(count, page, size = CONFIG.PAGE_SIZE) {
  const tam = Number(size) > 0 ? Number(size) : 25;
  const pages = Math.max(1, Math.ceil((Number(count) || 0) / tam));
  if (pages <= 1) return html`<div class="pager">${num(count)} registros</div>`;
  return html`<div class="pager"><span>${num(count || 0)} registros · página ${(Number(page) || 0) + 1} de ${pages}</span>
    <button class="btn sm" data-page="${page - 1}" ${page <= 0 ? 'disabled' : ''}>Anterior</button>
    <button class="btn sm" data-page="${page + 1}" ${page >= pages - 1 ? 'disabled' : ''}>Siguiente</button></div>`;
}
