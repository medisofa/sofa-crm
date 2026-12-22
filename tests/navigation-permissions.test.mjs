// Reference taken from unmodified 6aeaeb1. Changes require explicit review per role.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import * as p from '../js/utils/permissions.js';

const expected = JSON.parse(await readFile(new URL('./navigation-5.72.0.json', import.meta.url)));
const routes = items => items.map(i => i.route).sort();
assert.deepEqual(Object.keys(p.ROLES).sort(), Object.keys(expected).sort());
for (const [role, snapshot] of Object.entries(expected)) {
  assert.deepEqual(routes(p.allRoutes().filter(i => i.roles.includes(role))), snapshot.allowed, role + ' allowed routes');
  assert.deepEqual(routes(p.visibleNav(role).flatMap(g => g.items)), snapshot.menu, role + ' menu routes');
  assert.deepEqual(routes(p.extraNav(role)), snapshot.extra, role + ' extra routes');
  assert.equal(p.canOpen('#/permisos', role), ['admin', 'super_admin'].includes(role), role);
  assert.equal(p.canOpen('#/usuarios', role), ['admin', 'super_admin'].includes(role), role);
}
p.aplicarMenu({admin:{contratos:{en_menu:false}},client:{usuarios:{en_menu:true}}});
assert.equal(p.visibleNav('admin').flatMap(g=>g.items).some(i=>i.route==='contratos'),false);
assert.equal(p.extraNav('admin').some(i=>i.route==='contratos'),true);
assert.equal(p.canSee('usuarios','client'),false);
p.olvidarMenu();
console.log('PASS: 11 role baselines unchanged, menu overrides respected, no added privileges.');
