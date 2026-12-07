import { h } from '../services/iter18.js';
import { managementCatalog } from '../utils/gestion-catalog.js';

export async function render(root, ctx = {}) {
  root.replaceChildren();
  const sections = managementCatalog(ctx.role);
  if (!sections.length) {
    root.append(h('p', { role: 'alert' }, 'Este centro está reservado a la gerencia de SoFa.'));
    return;
  }
  const search = h('input', { type: 'search', id: 'gestion-search', placeholder: 'Buscar tarea, facturación, guías…' });
  const cards = h('div');
  const count = h('p', { role: 'status', 'aria-live': 'polite', class: 'muted' });
  const draw = () => {
    const normalize = (s) => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLocaleLowerCase('es');
    const term = normalize(search.value.trim());
    const filtered = sections.map((section) => ({ ...section, links: section.links.filter((link) =>
      normalize(`${section.title} ${section.description} ${link.label}`).includes(term))
    })).filter((section) => section.links.length);
    cards.replaceChildren(...filtered.map((section) => h('section', { class: 'i18-card' },
      h('h3', {}, section.title), h('p', {}, section.description),
      h('div', { class: 'i18-bar', style: 'flex-wrap:wrap' }, section.links.map((link) =>
        h('a', { href: `#/${link.route}`, class: 'i18-btn i18-sec', style: 'min-height:44px;display:inline-flex;align-items:center' }, link.label))))));
    count.textContent = filtered.length ? `${filtered.reduce((n, s) => n + s.links.length, 0)} accesos disponibles` : 'Sin coincidencias. Pruebe con otro término.';
  };
  root.append(h('div', { class: 'i18-wrap' },
    h('h2', {}, 'Centro de gestión SoFa'),
    h('p', { class: 'i18-sub' }, 'Empresa SoFa · Resolver pendientes y acompañar al médico y a la secretaria.'),
    h('p', {}, 'Cada pantalla conserva sus filtros y permisos. Este centro no agrega datos entre consultorios ni concede acceso a expedientes clínicos.'),
    h('label', { for: 'gestion-search' }, 'Buscar un acceso'), search, count, cards,
    h('section', { class: 'i18-card' }, h('h3', {}, 'Funciones pendientes de integración'),
      h('p', {}, 'La bitácora de uso por usuario, las sugerencias automáticas de guías y las noticias verificadas por especialidad todavía no están disponibles. No se muestran cifras simuladas ni noticias sin verificar.'))));
  search.addEventListener('input', draw);
  draw();
}
export default render;
