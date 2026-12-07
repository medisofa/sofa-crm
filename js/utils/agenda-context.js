/** Selecciones de interfaz en memoria. Nunca constituyen autorización del servidor. */
let scope = '';
let selection = {};
let generation = 0;

export function agendaScope(ctx) {
  const user = ctx?.session?.user?.id;
  const org = ctx?.membership?.organization_id;
  if (!user || !org) return '';
  return JSON.stringify([user, org, ctx.role || '', ctx.viewAs?.sessionId || '']);
}

export function agendaContext(ctx) {
  const next = agendaScope(ctx);
  if (!next || next !== scope) { scope = next; selection = {}; generation += 1; }
  return selection;
}

/** Reinicia también la memoria histórica de cada módulo al cambiar de identidad. */
export function scopeAgendaMemory(mem, ctx, defaults) {
  const current = agendaContext(ctx);
  if (!agendaScope(ctx) || mem._generation !== generation) Object.assign(mem, defaults, { _generation: generation });
  return current;
}
