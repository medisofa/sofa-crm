/** SOFA · Mi perfil: datos, contraseña y sesiones */
import { html, render as paint, $ } from '../utils/dom.js';
import { toast, friendlyError, busy, fieldError, loadInto, confirmDialog } from '../utils/ui.js';
import { getProfile, updateProfile, myRecentProfileChanges, ackProfileChanges } from '../services/admin.js';
import { listMyTrustedDevices, revokeTrustedDevice, revokeAllMyTrustedDevices, renameTrustedDevice } from '../services/auth-devices.js';
import { clearTrustedDevice } from '../supabase.js';
import { passwordProblem, isPhone } from '../utils/validation.js';
import { signOut } from '../auth.js';
import { dateTime } from '../utils/formatters.js';

const FIELD_LABEL = { full_name: 'Nombre completo', phone: 'Teléfono' };
const dash = (v) => (v == null || v === '' ? '—' : String(v));

export async function render(main, ctx) {
  paint(main, html`
    <div class="page-head"><div class="t"><h2>Mi perfil</h2><p>${ctx.session.user.email}</p></div></div>
    <div id="pf-aviso"></div>
    <div class="grid two">
      <div class="card"><h2>Datos personales</h2><p class="sub">Tu nombre aparece en el historial y en la auditoría.</p><div id="pf"></div></div>
      <div class="card"><h2>Cambiar contraseña</h2><p class="sub">Al menos 10 caracteres, con letras y números.</p>
        <form id="fp" novalidate>
          <div class="field"><label for="np1">Contraseña nueva</label><input id="np1" type="password" autocomplete="new-password"></div>
          <div class="field"><label for="np2">Repite la contraseña</label><input id="np2" type="password" autocomplete="new-password"></div>
          <button class="btn primary" type="submit">Actualizar contraseña</button>
        </form></div>
      <div class="card"><h2>Accesos</h2><p class="sub">Organizaciones y roles asignados por el Super Admin.</p>
        <div class="list">${ctx.memberships.map((m) => html`<div class="li"><div class="b"><div class="t1">${m.organization}</div><div class="t2">${m.role_name}</div></div>${m.organization_id === ctx.membership.organization_id ? html`<span class="pill ok">Activa</span>` : ''}</div>`)}</div></div>
      <div class="card"><h2>Sesiones</h2><p class="sub">Sesión actual iniciada ${dateTime(ctx.session.user.last_sign_in_at)}.</p>
        <button class="btn danger" id="outAll">Cerrar sesión en todos los dispositivos</button></div>
      <div class="card" style="grid-column:1/-1"><h2>Equipos de confianza</h2>
        <p class="sub">Dispositivos donde marcaste «Confiar en este equipo» al iniciar sesión. En ellos, SOFA no te pide el código de verificación en dos pasos durante 60 días. Revoca el acceso de cualquier equipo que ya no uses.</p>
        <div id="trustedDevices" aria-live="polite"></div>
      </div>
    </div>`);

  // 5.35.10 · Aviso cuando otra persona (Super Admin) editó tu perfil desde la última vez que lo marcaste como visto.
  (async () => {
    try {
      const data = await myRecentProfileChanges();
      if (!data || !data.pending) return;
      drawAviso($('#pf-aviso', main), data);
    } catch (_) { /* silencioso: el aviso es un extra */ }
  })();

  const pf = $('#pf', main);
  const p = await loadInto(pf, () => getProfile(ctx.session.user.id), (p) => html`<form id="fd" novalidate>
      <div class="field"><label for="fn">Nombre completo</label><input id="fn" value="${p.full_name || ''}" autocomplete="name" maxlength="120"></div>
      <div class="field"><label for="ph">Teléfono</label><input id="ph" value="${p.phone || ''}" autocomplete="tel" inputmode="tel" placeholder="8095551234"></div>
      <button class="btn primary" type="submit">Guardar</button></form>`, { isEmpty: (d) => !d });
  if (p) $('#fd', main).addEventListener('submit', async (e) => {
    e.preventDefault();
    const fn = $('#fn', main), ph = $('#ph', main);
    fieldError(fn, fn.value.trim().length < 3 ? 'Escribe tu nombre completo.' : null);
    fieldError(ph, isPhone(ph.value) ? null : 'Solo números, 10 a 15 dígitos.');
    if (fn.value.trim().length < 3 || !isPhone(ph.value)) return;
    await busy(e.submitter, async () => {
      try { await updateProfile(ctx.session.user.id, { full_name: fn.value.trim(), phone: ph.value.replace(/[\s()-]/g, '') || null }); toast('Datos guardados', 'ok'); }
      catch (err) { toast(friendlyError(err), 'bad'); }
    });
  });

  $('#fp', main).addEventListener('submit', async (e) => {
    e.preventDefault();
    const a = $('#np1', main), b = $('#np2', main);
    const prob = passwordProblem(a.value);
    fieldError(a, prob); fieldError(b, !prob && a.value !== b.value ? 'Las contraseñas no coinciden.' : null);
    if (prob || a.value !== b.value) return;
    await busy(e.submitter, async () => {
      const { error } = await ctx.sb.auth.updateUser({ password: a.value });
      if (error) { toast(friendlyError(error), 'bad'); return; }
      a.value = ''; b.value = '';
      // 5.50.0 · Al cambiar la contraseña, se revocan todos los equipos de confianza.
      // Si alguien había comprometido un token de dispositivo, la ventana se cierra con
      // el cambio de contraseña. Best-effort: si falla, igual muestra "actualizada".
      try { await revokeAllMyTrustedDevices('password_changed'); clearTrustedDevice(); await drawTrustedDevices(); }
      catch (_) { /* silencioso: el cambio ya fue exitoso */ }
      toast('Contraseña actualizada', 'ok');
    });
  });
  $('#outAll', main).addEventListener('click', async () => {
    if (!await confirmDialog('Cerrar sesión en todos los dispositivos', 'Esto cerrará tu sesión en todos los navegadores y dispositivos donde la tengas abierta. Tendrás que volver a iniciar sesión. ¿Continuar?', 'Cerrar en todos', true)) return;
    // 5.50.0 · Al cerrar sesión global, también se revocan todos los equipos de confianza.
    try { await revokeAllMyTrustedDevices('user_signout_all'); clearTrustedDevice(); }
    catch (_) { /* seguimos con el signOut igual */ }
    signOut('salida', 'global');
  });

  // 5.50.0 · Equipos de confianza
  const trustedBox = $('#trustedDevices', main);
  const fmtAgent = (ua) => {
    if (!ua) return 'navegador desconocido';
    const m = ua.match(/\(([^)]+)\)/);
    const platform = m ? m[1].split(';')[0].trim() : '';
    const browser = /Chrome\/([\d.]+)/.test(ua) ? 'Chrome' :
                    /Safari\//.test(ua) && !/Chrome/.test(ua) ? 'Safari' :
                    /Firefox\/([\d.]+)/.test(ua) ? 'Firefox' :
                    /Edg\//.test(ua) ? 'Edge' : 'navegador';
    return `${platform ? platform + ' · ' : ''}${browser}`;
  };
  async function drawTrustedDevices() {
    await loadInto(trustedBox, () => listMyTrustedDevices(), (rows) => {
      if (!rows.length) return html`<p class="small muted">Este equipo no está marcado como de confianza. La próxima vez que inicies sesión, marca la casilla «Confiar en este equipo» tras verificar el código en dos pasos.</p>`;
      return html`<div class="list">${rows.map((d) => html`<div class="li" data-id="${d.id}">
        <div class="b">
          <div class="t1">${d.label || fmtAgent(d.user_agent)} ${d.is_current ? html`<span class="pill ok">Este equipo</span>` : ''}</div>
          <div class="t2 small muted">Registrado ${dateTime(d.created_at)} · Último uso ${dateTime(d.last_seen_at)} · Expira en ${d.days_left} día${d.days_left === 1 ? '' : 's'}</div>
        </div>
        <div class="row-actions" style="display:flex;gap:6px;flex-wrap:wrap">
          <button class="btn sm" data-rename="${d.id}" data-label="${d.label || ''}" type="button">Renombrar</button>
          <button class="btn sm danger" data-revoke="${d.id}" data-current="${d.is_current}" type="button">Revocar</button>
        </div>
      </div>`)}
      <div style="margin-top:12px">
        <button class="btn danger sm" id="revokeAllTrust" type="button">Revocar todos los equipos de confianza</button>
      </div>`;
    }, { isEmpty: () => false, empty: null });
  }
  await drawTrustedDevices();
  trustedBox.addEventListener('click', async (e) => {
    const rev = e.target.closest('[data-revoke]');
    if (rev) {
      const id = rev.dataset.revoke;
      const isCurrent = rev.dataset.current === 'true';
      const msg = isCurrent
        ? 'Vas a revocar ESTE equipo. Al cerrar o recargar la página, deberás volver a iniciar sesión y verificar en dos pasos. ¿Continuar?'
        : '¿Revocar este equipo? La próxima vez que inicie sesión desde allí, SOFA le pedirá la verificación en dos pasos.';
      if (!await confirmDialog('Revocar equipo de confianza', msg, 'Revocar', true)) return;
      try {
        await revokeTrustedDevice(id);
        if (isCurrent) clearTrustedDevice();
        await drawTrustedDevices();
        toast('Equipo revocado', 'ok');
      } catch (err) { toast(friendlyError(err), 'bad'); }
      return;
    }
    const ren = e.target.closest('[data-rename]');
    if (ren) {
      const id = ren.dataset.rename;
      const actual = ren.dataset.label || '';
      const nuevo = window.prompt('Nombre para este equipo (máx. 80 caracteres):', actual);
      if (nuevo == null) return;
      try { await renameTrustedDevice(id, nuevo.slice(0, 80)); await drawTrustedDevices(); toast('Nombre guardado', 'ok'); }
      catch (err) { toast(friendlyError(err), 'bad'); }
      return;
    }
    if (e.target.id === 'revokeAllTrust') {
      if (!await confirmDialog('Revocar todos los equipos de confianza', 'Todos los equipos marcados como de confianza perderán ese privilegio. La próxima vez que inicies sesión desde cualquiera de ellos, SOFA pedirá verificación en dos pasos. ¿Continuar?', 'Revocar todos', true)) return;
      try {
        const n = await revokeAllMyTrustedDevices('user_revoke_all_from_profile');
        clearTrustedDevice();
        await drawTrustedDevices();
        toast(`${n} equipo${n === 1 ? '' : 's'} revocado${n === 1 ? '' : 's'}`, 'ok');
      } catch (err) { toast(friendlyError(err), 'bad'); }
    }
  });
}

/** 5.35.10 / 5.35.11 · Renderiza el aviso de cambios en el perfil + accesos (rol/org)
 *  hechos por otro usuario. Un solo botón «Entendido» marca todo como visto. */
function drawAviso(container, data) {
  if (!container || !data || !data.pending) return;
  const entries = data.entries || [];
  const first = entries[0];
  const whoAll = [...new Set(entries.map((e) => e.by_name || 'el equipo de SOFA'))].join(', ');
  const hasAccess = entries.some((e) => e.kind === 'access');
  const hasProfile = entries.some((e) => e.kind === 'profile');
  const titulo = hasAccess && hasProfile
    ? 'Un administrador cambió tu perfil y tus accesos'
    : hasAccess ? 'Un administrador cambió tus accesos' : 'Un administrador editó tu perfil';
  paint(container, html`
    <div class="card" style="border-left:4px solid var(--warn,#b8860b);margin-bottom:14px">
      <h3 style="margin-top:0">${titulo}</h3>
      <p class="sub"><b>${whoAll}</b> realizó cambios el ${dateTime(first.at)}${entries.length > 1 ? ` (y ${entries.length - 1} más antes)` : ''}.</p>
      <div class="list">${entries.map(renderEntry)}</div>
      <div class="toolbar" style="margin:10px 0 0"><button class="btn" id="pf-aviso-ok" type="button">Entendido</button></div>
    </div>`);
  container.querySelector('#pf-aviso-ok')?.addEventListener('click', async () => {
    try { await ackProfileChanges(); paint(container, html``); }
    catch (err) { toast(friendlyError(err), 'bad'); }
  });
}

function renderEntry(e) {
  const when = html`<div class="t2">${dateTime(e.at)} · ${e.by_name || '—'}</div>`;
  if (e.kind === 'profile') {
    return html`<div class="li"><div class="b">${when}
      <ul class="small" style="margin:4px 0 0 18px">${Object.entries(e.changes || {}).map(([k, v]) => html`<li>
        <b>${FIELD_LABEL[k] || k}</b>: ${dash(v.from)} → ${dash(v.to)}</li>`)}</ul>
    </div></div>`;
  }
  // kind === 'access'
  const c = e.changes || {};
  const orgLabel = c.organization_name || (c.organization_id ? `organización ${String(c.organization_id).slice(0, 8)}…` : 'una organización');
  const op = (e.op || '').toUpperCase();
  let linea;
  if (op === 'INSERT') linea = html`Te dieron acceso a <b>${orgLabel}</b>${c.role_to ? html` como <b>${c.role_to}</b>` : ''}.`;
  else if (op === 'DELETE') linea = html`Te quitaron de <b>${orgLabel}</b>${c.role_removed ? html` (eras <b>${c.role_removed}</b>)` : ''}.`;
  else {
    const partes = [];
    if (c.role_from && c.role_to && c.role_from !== c.role_to) partes.push(html`rol <b>${c.role_from}</b> → <b>${c.role_to}</b>`);
    if (c.is_active_to === false) partes.push(html`acceso <b>desactivado</b>`);
    else if (c.is_active_to === true) partes.push(html`acceso <b>reactivado</b>`);
    linea = html`Tu acceso a <b>${orgLabel}</b> cambió${partes.length ? ': ' : '.'}${partes.map((p, i) => html`${i ? ', ' : ''}${p}`)}${partes.length ? '.' : ''}`;
  }
  return html`<div class="li"><div class="b">${when}<div class="small">${linea}</div></div></div>`;
}
