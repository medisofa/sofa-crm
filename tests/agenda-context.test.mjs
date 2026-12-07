import assert from 'node:assert/strict';
import { agendaContext, scopeAgendaMemory } from '../js/utils/agenda-context.js';

const ctx = (user, org, role = 'capturer', sessionId) => ({ session: { user: { id: user } }, membership: { organization_id: org }, role, viewAs: sessionId ? { sessionId } : null });
const a = ctx('synthetic-a', 'synthetic-org-a');
const b = ctx('synthetic-b', 'synthetic-org-a');
const c = ctx('synthetic-a', 'synthetic-org-b');
const mem = { provider: '', date: '' };
const defaults = { provider: '', date: '' };
Object.assign(scopeAgendaMemory(mem, a, defaults), { provider: 'synthetic-provider', date: '2026-12-03' });
mem.provider = 'synthetic-provider';
assert.equal(agendaContext(a).provider, 'synthetic-provider');
assert.deepEqual(agendaContext(b), {});
assert.equal(scopeAgendaMemory(mem, b, defaults).provider, undefined);
assert.equal(mem.provider, '');
agendaContext(b).center = 'synthetic-center';
assert.deepEqual(agendaContext(c), {});
agendaContext(c).center = 'synthetic-center';
assert.deepEqual(agendaContext(ctx('synthetic-a', 'synthetic-org-b', 'capturer', 'support-1')), {});
assert.deepEqual(agendaContext({}), {});
// Una vista no visitada durante el cambio no debe recuperar memoria anterior al volver.
scopeAgendaMemory(mem, a, defaults);
mem.provider = 'synthetic-old-provider';
scopeAgendaMemory({}, b, {});
scopeAgendaMemory({}, a, {});
scopeAgendaMemory(mem, a, defaults);
assert.equal(mem.provider, '');
console.log('PASS: agenda context is discarded on identity, organization, support session or missing scope.');
