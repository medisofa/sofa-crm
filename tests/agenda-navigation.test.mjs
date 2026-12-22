import assert from 'node:assert/strict';
import { AGENDA_WORKSPACE_ENABLED, agendaNavigation } from '../js/utils/agenda-navigation.js';
import { homeRoute, canSee, visibleNav, aplicarMenu, olvidarMenu, ROLES } from '../js/utils/permissions.js';

assert.equal(AGENDA_WORKSPACE_ENABLED, false);
assert.equal(homeRoute('capturer'), 'mi-dashboard');
assert.equal(homeRoute('capturer', true), 'agenda');
for (const role of Object.keys(ROLES)) {
  if (role !== 'capturer') assert.equal(homeRoute(role, true), homeRoute(role), role);
  assert.equal(String(agendaNavigation(role, 'agenda')), '');
  const output = String(agendaNavigation(role, 'agenda', true));
  for (const route of ['agenda', 'agenda-semana', 'recepcion', 'flujo-pacientes']) {
    assert.equal(output.includes(`href="#/${route}"`), canSee(route, role), `${role}: ${route}`);
  }
}
assert.match(String(agendaNavigation('capturer', 'agenda', true)), /aria-current="page"/);
const routes = (role, enabled) => visibleNav(role, enabled).flatMap(g => g.items.map(i => i.route));
for (const role of Object.keys(ROLES)) {
  assert.deepEqual([...routes(role, true)].sort(), [...routes(role, false)].sort(), `${role}: unchanged menu routes`);
  if (!['capturer', 'client'].includes(role)) assert.deepEqual(visibleNav(role, true), visibleNav(role, false), role);
}
assert.deepEqual(visibleNav('capturer', true)[0].items.map(i => i.route), ['agenda', 'pacientes', 'captura', 'reclamaciones', 'documentos-consultorio', 'autoentrenamiento', 'perfil']);
assert.deepEqual(visibleNav('client', true)[0].items.map(i => i.route), ['mi-panel', 'agenda', 'pacientes', 'captura', 'historia-clinica', 'hospitalizacion', 'mi-productividad', 'mi-ficha', 'perfil']);
aplicarMenu({capturer:{pacientes:{en_menu:false}}});
assert.ok(!routes('capturer', true).includes('pacientes'));
aplicarMenu({capturer:{agenda:{en_menu:false}}});
assert.equal(homeRoute('capturer', true), 'mi-dashboard');
assert.ok(!routes('capturer', true).includes('agenda'));
olvidarMenu();
console.log('PASS: reversible agenda home and navigation respect all 11 roles.');
