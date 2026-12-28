import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import test from 'node:test';
import { MODULES } from '../js/router.js';
import { allRoutes, ROLES, homeRoute, canOpen, visibleNav, extraNav } from '../js/utils/permissions.js';
import { ROUTE_ICON } from '../js/utils/route-icons.js';

test('Cada ruta tiene un módulo e icono y aparece una sola vez', () => {
  const routes = allRoutes().map(item => item.route);
  assert.deepEqual(routes.sort(), Object.keys(MODULES).sort());
  for (const name of routes) {
    assert.ok(ROUTE_ICON[name], name);
    assert.ok(existsSync(new URL('../js/modules/' + MODULES[name], import.meta.url)), name);
  }
});

test('Cada rol conserva un inicio válido y enlaces permitidos en ambos modos de Agenda', () => {
  for (const role of Object.keys(ROLES)) {
    for (const enabled of [true, false]) {
      const home = homeRoute(role, enabled);
      assert.ok(canOpen(home, role), role + ' / ' + home);
      const items = visibleNav(role, enabled).flatMap(g => g.items).concat(extraNav(role));
      assert.equal(new Set(items.map(i => i.route)).size, items.length, role);
      for (const item of items) assert.ok(canOpen(item.route, role), role + ' / ' + item.route);
    }
  }
});
