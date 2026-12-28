/** Componentes de presentación del médico. Sin consultas ni estado compartido. */
import { h } from '../services/iter18.js';
import { canOpen } from '../utils/permissions.js';

export function reportNavigation(role, current) {
  const links = [['mi-dinero', 'Finanzas'], ['mi-productividad', 'Productividad']]
    .filter(([route]) => canOpen(`#/${route}`, role));
  if (links.length < 2) return null;
  return h('nav', { class: 'mr-nav', 'aria-label': 'Reportes del consultorio' },
    links.map(([route, label]) => h('a', {
      href: `#/${route}`, 'aria-current': route === current ? 'page' : null
    }, label)));
}

/** Se conserva el valor textual aun si el denominador no permite proporciones. */
export function reportBars(title, items, total, format) {
  if (!items.length) return null;
  return h('section', { class: 'mr-bars', 'aria-label': title },
    h('h3', {}, title),
    items.map(({ label, value }) => h('div', { class: 'mr-item' },
      h('div', {}, h('span', {}, label || '—'), h('b', {}, format(value))),
      Number.isFinite(Number(total)) && total > 0 && value != null && value !== '' &&
        Number(value) >= 0 && Number(value) <= Number(total)
        ? h('progress', { max: total, value, 'aria-hidden': 'true' }) : null)));
}
