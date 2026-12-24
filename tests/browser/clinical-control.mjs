// ETAPA 02 · Contrato de interfaz de 8.1. Todas las solicitudes se resuelven localmente.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = new URL('../../', import.meta.url);
const browser = await chromium.launch({ executablePath: '/usr/bin/chromium', args: ['--no-sandbox'] });
try {
  const page = await browser.newPage({ serviceWorkers: 'block' });
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
    const { origin, pathname } = new URL(route.request().url());
    if (origin !== 'http://127.0.0.1:8881') return route.abort();
    if (pathname === '/') return route.fulfill({ contentType: 'text/html', body: '<main></main>' });
    if (!pathname.startsWith('/js/') || !pathname.endsWith('.js')) return route.abort();
    const body = pathname === '/js/supabase.js'
      ? 'export const sb = () => window.mockDB;'
      : await readFile(new URL(pathname.slice(1), root));
    return route.fulfill({ contentType: 'text/javascript', body });
  });
  await page.goto('http://127.0.0.1:8881/');
  await page.evaluate(async () => {
    window.calls = [];
    window.mockDB = {
      from(table) {
        if (table !== 'organizations') throw new Error(table);
        return {
          select() { return this; },
          eq() { return this; },
          order() { return { data: ['a', 'b'].map(id => ({ id, legal_name: 'QA ' + id })) }; }
        };
      },
      async rpc(name, args) {
        window.calls.push({ name, args });
        switch (name) {
          case 'clinical_set_mode': return { data: true };
          case 'clinical_status':
            return { data: { mode: args.p_org === 'a' ? 'prueba' : 'desactivada', require_mfa: true } };
          case 'clinical_import_authors': return { data: { authors: [], batches: [] } };
          case 'clinical_access_pending': return { data: [] };
          case 'clinical_access_request': return { data: true };
          default: throw new Error(name);
        }
      }
    };
    const { render } = await import('/js/modules/hc-control.js');
    await render(document.querySelector('main'));
  });
  const requests = () => page.evaluate(() => window.calls.filter(c => c.name === 'clinical_access_request'));
  const ask = page.getByRole('button', { name: 'Pedir autorización al médico' });
  assert.equal(await page.locator('#hcc-mfa').isChecked(), true);
  assert.equal(await page.locator('#hcc-minutes').inputValue(), '15');
  await page.fill('#hcc-reason', '   ');
  await ask.click();
  await page.getByText('Escriba el motivo.').waitFor();
  assert.deepEqual(await requests(), []);
  await page.selectOption('#hcc-minutes', '30');
  await page.fill('#hcc-reason', '  Revisión QA  ');
  await ask.click();
  await page.getByText(/Solicitud enviada/).waitFor();
  assert.deepEqual(await requests(), [{
    name: 'clinical_access_request', args: { p_org: 'a', p_minutes: 30, p_reason: 'Revisión QA' }
  }]);
  await page.selectOption('#hcc-org', 'b');
  await page.locator('#hcc-access').waitFor({ state: 'detached' });
  assert.equal(await page.locator('#hcc-mode').inputValue(), 'desactivada');
  assert.equal(await ask.count(), 0);
  assert.equal(await page.getByText(/Solicitud enviada/).count(), 0);
  assert.deepEqual(await page.evaluate(() => window.calls.filter(c => c.args.p_org === 'b')),
    [{ name: 'clinical_status', args: { p_org: 'b' } }]);
  // Retener una respuesta local hasta que ya se haya pintado el siguiente consultorio.
  async function deferNext(name) {
    await page.evaluate(target => {
      const original = window.mockDB.rpc;
      window.mockDB.rpc = async (method, args) => {
        if (method !== target) return original(method, args);
        window.mockDB.rpc = original;
        const response = await original(method, args);
        return new Promise(resolve => {
          window.releaseQA = fail => resolve(fail ? { error: { message: 'Error anterior QA' } } : response);
        });
      };
    }, name);
  }
  async function release(fail) {
    await page.evaluate(async flag => {
      window.releaseQA(flag);
      delete window.releaseQA;
      await new Promise(requestAnimationFrame);
    }, fail);
  }
  for (const fail of [false, true]) {
    await deferNext('clinical_status');
    await page.selectOption('#hcc-org', 'a');
    await page.waitForFunction(() => !!window.releaseQA);
    await page.selectOption('#hcc-org', 'b');
    await page.locator('#hcc-mode').waitFor();
    await release(fail);
    assert.equal(await page.locator('#hcc-mode').inputValue(), 'desactivada');
    assert.equal(await ask.count(), 0);
    assert.equal(await page.getByText('Error anterior QA').count(), 0);
  }
  await page.selectOption('#hcc-org', 'a');
  await ask.waitFor();
  await deferNext('clinical_set_mode');
  await page.getByRole('button', { name: 'Guardar', exact: true }).click();
  await page.waitForFunction(() => !!window.releaseQA);
  await page.selectOption('#hcc-org', 'b');
  await page.locator('#hcc-access').waitFor({ state: 'detached' });
  await release(false);
  assert.equal(await page.getByText('Guardado.', { exact: true }).count(), 0);
  assert.equal(await page.locator('#hcc-mode').inputValue(), 'desactivada');
  await page.getByRole('button', { name: 'Guardar', exact: true }).click();
  await page.getByText('Guardado.', { exact: true }).waitFor();
  assert.equal(await page.locator('#hcc-mode').inputValue(), 'desactivada');
  assert.deepEqual(errors, []);
  console.log('PASS: motivo, duración, consultorio y modo clínico desactivado');
} finally {
  await browser.close();
}
