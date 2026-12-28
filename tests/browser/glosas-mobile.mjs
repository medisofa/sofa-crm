// Glosas. Todos los datos son sintéticos y las solicitudes permanecen en memoria.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = new URL('../../', import.meta.url);
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'] });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, serviceWorkers: 'block' });
  page.setDefaultTimeout(4500);
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
    const { origin, pathname } = new URL(route.request().url());
    if (origin !== 'http://127.0.0.1:8881') return route.abort();
    if (pathname === '/') return route.fulfill({ contentType: 'text/html', body: '<meta charset="utf-8"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><main class="page"></main>' });
    if (pathname === '/js/config.js') return route.fulfill({ contentType: 'text/javascript', body: 'export const CONFIG={PAGE_SIZE:25};' });
    if (!/^\/(js|css)\/.*\.(js|css)$/.test(pathname)) return route.abort();
    const body = pathname === '/js/supabase.js' ? 'export const sb=()=>window.mockDB; export const clearTrustedDevice=()=>{};'
      : await readFile(new URL(pathname.slice(1), root));
    return route.fulfill({ contentType: pathname.endsWith('.css') ? 'text/css' : 'text/javascript', body });
  });
  await page.goto('http://127.0.0.1:8881/');
  await page.evaluate(async () => {
    const records = [
      ['104', 'Alba', 'Falta de autorización', 12500, 0],
      ['108', 'Brisa', 'Diferencia de tarifa', 22000, 3],
      ['111', 'Cielo', 'Documento incompleto', 8000, 18]
    ].map(([id, ars, reason, amount, days]) => ({
      id, glosa_folio: 'GL-' + id, folio: 'RAD-' + id, provider_name: 'Médico ficticio', ars_name: 'ARS ' + ars,
      main_reason: reason, amount, in_dispute: amount, status: 'pendiente', days_left: days, appeal_deadline: new Date(Date.UTC(2026, 11, 28 + days)).toISOString().slice(0, 10)
    }));
    window.mockDB = {
      from(name) {
        let data = name === 'v_glosas' ? records : [];
        const query = new Proxy({}, { get: (_, key) => key === 'then' ? resolve => resolve({data, count: data.length}) : () => {
          if (key === 'not') data = [{ ...records[0], status: 'aceptada', in_dispute: 0 }];
          return query;
        } });
        return query;
      },
      async rpc() { return { data: [{ total_recovered: 24000, total_accepted: 6000, total_count: 5, total_amount: 72500,
        total_in_dispute: 42500, soon_count: 2, sla15_count: 2, sla15_amount: 34500 }] }; }
    };
    const { render } = await import('/js/modules/glosas.js');
    await render(document.querySelector('main'), {role: 'client'});
  });
  const cards = page.locator('.gl-cards details');
  await cards.first().waitFor();
  assert.equal(await page.locator('.gl-metrics progress').getAttribute('value'), '80');
  assert.equal(await cards.count(), 3);
  assert.match(await cards.first().innerText(), /Vence hoy/);
  assert.equal(await page.locator('#bank').count(), 0);
  if (process.env.SOFA_GLOSAS_SHOT) await page.screenshot({ path: process.env.SOFA_GLOSAS_SHOT });
  await page.selectOption('#gl-order', 'amount');
  assert.match(await cards.first().innerText(), /GL-108/);
  await page.click('#gl-soon');
  assert.equal(await cards.count(), 2);
  await cards.first().locator('summary').click();
  assert.equal(await cards.first().locator('a').getAttribute('href'), '#/glosas/108');
  await page.click('[data-g=resueltas]');
  await cards.first().waitFor();
  assert.equal(await cards.count(), 1);
  assert.ok(await page.locator('#gl-soon').isDisabled());
  for (const width of [320, 700, 1280, 390]) {
    await page.setViewportSize({width, height: 844});
    await page.locator(width === 1280 ? '.gl-table' : '.gl-cards details').first().waitFor();
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, String(width));
  }
  assert.deepEqual(errors, []);
  console.log('Glosas · controles móviles, tasa, acceso y escritorio OK');
} finally { await browser.close(); }
