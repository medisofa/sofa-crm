import test from 'node:test';
import assert from 'node:assert/strict';
import { ROLES, canSee, visibleNav } from '../../js/utils/permissions.js';
import { managementCatalog } from '../../js/utils/gestion-catalog.js';

test('management entry and catalog are restricted to management roles', () => {
  for (const role of [...Object.keys(ROLES), undefined, 'unknown']) {
    const manager = ['admin', 'super_admin'].includes(role);
    assert.equal(canSee('gestion-sofa', role), manager);
    assert.equal(managementCatalog(role).length > 0, manager);
    for (const section of managementCatalog(role)) {
      for (const link of section.links) assert.ok(canSee(link.route, role));
    }
  }
});

test('Agenda and Pacientes share Atención without duplicate doctor navigation', () => {
  const groups = visibleNav('client');
  const attention = groups.find((g) => g.key === 'atencion');
  assert.ok(attention.items.some((i) => i.route === 'agenda'));
  assert.ok(attention.items.some((i) => i.route === 'pacientes'));
  const routes = groups.flatMap((g) => g.items.map((i) => i.route));
  assert.equal(new Set(routes).size, routes.length);
  assert.equal(routes.includes('gestion-sofa'), false);
  assert.equal(canSee('historia-clinica', 'capturer'), false);
});

test('management keeps clinic billing separate from company finances', () => {
  const catalog = managementCatalog('admin');
  const clinic = catalog.find((s) => s.title.includes('del consultorio'));
  const company = catalog.find((s) => s.title.includes('finanzas de SoFa'));
  assert.ok(clinic.links.some((l) => l.route === 'radicaciones'));
  assert.ok(company.links.some((l) => l.route === 'suscripciones'));
  assert.ok(!company.links.some((l) => l.route === 'radicaciones'));
});
