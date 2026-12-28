// Todo el tráfico se intercepta localmente. Sin sesiones ni equipos reales.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROME || '/usr/bin/chromium', args: ['--no-sandbox'] });
try {
  const page = await browser.newPage();
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
    const { origin, pathname } = new URL(route.request().url());
    if (origin !== 'http://127.0.0.1:8842') return route.abort();
    if (pathname === '/') return route.fulfill({ contentType:'text/html', body:'<main></main>' });
    const body = pathname === '/js/modules/seguridad.js'
      ? "export const mfaState=async()=>({factor:{id:'qa'},current:'aal1'}),verifyStep=(box,id,done)=>done(),render=()=>{};"
      : await readFile(new URL('../..'+pathname, import.meta.url));
    return route.fulfill({ contentType:'text/javascript', body });
  });
  await page.addInitScript(() => {
    window.revoked = [];
    window.supabase = { createClient: (url, key, opts) => ({
      async rpc(name, args) {
        if (name === 'my_mfa_ok') return {data:opts.global.headers['x-sofa-trusted-device'] === 'a'.repeat(96)};
        if (name === 'revoke_trusted_device') { revoked.push(args.p_id); return {data:true}; }
        if (name === 'register_trusted_device') {
          if (window.mode === 'limit') return {error:{code:'23514'}};
          if (window.mode === 'empty') return {data:[]};
          return {data:[{id:'qa',device_token:'a'.repeat(96)}]};
        }
        throw Error(name);
      }
    }) };
    const save = Storage.prototype.setItem;
    Storage.prototype.setItem = function(k,v) {
      if (window.mode === 'blocked' && k === 'sofa-trusted-device') throw Error('blocked');
      return save.call(this,k,v);
    };
  });
  await page.goto('http://127.0.0.1:8842/');
  const enter = () => page.evaluate(async () => {
    const { pedirCodigo } = await import('/js/modules/entrada-mfa.js');
    return pedirCodigo(document.querySelector('main'), {onSalir(){}});
  });
  await page.evaluate(()=>sessionStorage.setItem('sofa-auth','qa-session'));
  assert.equal(await enter(),true);
  for (const [mode, message] of [['limit',/límite de 10/],['empty',/no confirmó/],['blocked',/almacenamiento/]]) {
    await page.evaluate(m=>window.mode=m,mode);
    await page.getByRole('button',{name:/Sí, confiar|Reintentar/}).click();
    await page.getByText(message).waitFor();
    assert.equal(await page.evaluate(()=>localStorage.getItem('sofa-auth')),null);
    assert.equal(await page.evaluate(()=>sessionStorage.getItem('sofa-auth')),'qa-session');
  }
  assert.deepEqual(await page.evaluate(()=>revoked),['qa']);
  await page.evaluate(()=>window.mode='ok');
  await Promise.all([page.waitForEvent('load'),page.getByText('Reintentar').click()]);
  assert.equal(await page.evaluate(()=>localStorage.getItem('sofa-auth')),'qa-session');
  assert.equal(await page.evaluate(()=>sessionStorage.getItem('sofa-auth')),null);
  assert.equal(await enter(),false);
  assert.deepEqual(errors,[]);
} finally { await browser.close(); }
