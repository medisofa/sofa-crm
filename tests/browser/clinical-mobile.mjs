// Historia clínica. Todos los datos son sintéticos y las solicitudes permanecen en memoria.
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
    if (!/^\/(js|css)\/.*\.(js|css)$/.test(pathname)) return route.abort();
    const body = pathname === '/js/supabase.js' ? 'export const sb=()=>window.mockDB; export const clearTrustedDevice=()=>{};'
      : await readFile(new URL(pathname.slice(1), root));
    return route.fulfill({ contentType: pathname.endsWith('.css') ? 'text/css' : 'text/javascript', body });
  });
  await page.goto('http://127.0.0.1:8881/');
  await page.evaluate(async () => {
    window.role = 'medico';
    window.mockDB = {
      from(table) {
        if (table !== 'providers') throw Error(table);
        return { select() { return this; }, eq() { return this; }, order() { return { data: [{ id: 'a', organization_id: 'qa', full_name: 'Médico de prueba' }] }; } };
      },
      async rpc(name) {
        switch (name) {
          case 'clinical_status': return { data: { mode: 'prueba', role: window.role, can_write: window.role === 'medico' } };
          case 'clinical_templates_list': case 'clinical_access_pending': case 'clinical_access_active': case 'clinical_orders_for': return { data: [] };
          case 'search_patients': return { data: [{ id: 'qa', name: 'Ana Ejemplo' }] };
          case 'clinical_record': return { data: { patient: { name: 'Ana Ejemplo', sex: 'F', birth_date: '1991-01-01' },
            summary: { alergias: 'Penicilina', antecedentes: 'Asma desde la infancia. Sin cirugías registradas.', medicamentos: 'No registrados' },
            consents: [{ kind: 'tratamiento_datos' }], notes: [{ date: '2026-12-14', template_name: 'Seguimiento', status: 'firmada' }], attachments: [] } };
          default: throw Error(name);
        }
      }
    };
    const { render } = await import('/js/modules/historia-clinica.js');
    await render(document.querySelector('main'), { role: 'client' });
  });
  async function openRecord() {
    await page.locator('#hc-q').fill('Ana');
    await page.locator('.hc-results button').click();
    await page.locator('.hc-allergy').waitFor();
  }
  await openRecord();
  if (process.env.SOFA_CLINICAL_SHOT) await page.screenshot({ path: process.env.SOFA_CLINICAL_SHOT });
  for (const width of [320, 390, 700, 1280]) {
    await page.setViewportSize({ width, height: 844 });
    const mobile = width <= 700;
    assert.equal(await page.locator('.hc-sections').isVisible(), mobile);
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true, String(width));
    if (!mobile) {
      assert.equal(await page.locator('.hc-panel:visible').count(), 4);
      continue;
    }
    for (const button of await page.locator('.hc-sections button').all()) {
      await button.click();
      assert.equal(await page.locator('.hc-panel:visible').count(), 1);
      assert.equal(await page.locator('.hc-panel:visible').getAttribute('id'), await button.getAttribute('aria-controls'));
      assert.equal(await page.locator('.hc-allergy').isVisible(), true);
    }
  }
  await page.setViewportSize({width: 390, height: 844});
  await page.locator('.hc-extra').click();
  assert.ok(await page.getByText('Adjuntar historia anterior').isVisible());
  await page.getByRole('button', { name: 'Bloquear' }).click();
  assert.equal(await page.getByText('Ana Ejemplo').count(), 0);
  await page.evaluate(() => { window.role = 'emergencia'; });
  await page.getByRole('button', { name: 'Continuar' }).click();
  await openRecord();
  assert.equal(await page.getByText('Nueva nota').count(), 0);
  assert.equal(await page.locator('.hc-extra').count(), 0);
  assert.deepEqual(errors, []);
  console.log('Historia clínica · móvil, escritorio, bloqueo y lectura de emergencia OK');
} finally { await browser.close(); }
