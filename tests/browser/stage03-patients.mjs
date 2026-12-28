// Datos sintéticos locales. Todas las peticiones se interceptan en Chromium.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { sample } from '../../scripts/qa-stage03.mjs';

const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = new URL('../../', import.meta.url);
const data = sample('2028-03-01');
const origin = 'http://127.0.0.1:8881';
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROME || '/usr/bin/chromium' });
try {
  for (const width of [360, 768, 1280]) {
    const page = await browser.newPage({ viewport: { width, height: 900 }, serviceWorkers: 'block' });
    page.setDefaultTimeout(5000);
    const errors = [];
    page.on('pageerror', e => errors.push(e.message));
    await page.route('**/*', async route => {
      const url = new URL(route.request().url());
      if (url.origin !== origin) {
        errors.push(url.origin);
        return route.abort();
      }
      if (url.pathname === '/') return route.fulfill({ contentType: 'text/html',
        body: '<meta name="viewport" content="width=device-width"><main></main>' });
      if (!url.pathname.startsWith('/js/')) return route.abort();
      const body = url.pathname === '/js/supabase.js' ? 'export const sb = () => window.mockDB;'
        : await readFile(new URL(url.pathname.slice(1), root));
      return route.fulfill({ contentType: 'text/javascript', body });
    });
    await page.goto(origin);
    await page.evaluate(async ({ orgs, patients, ars }) => {
      window.mockDB = {
        from(table) {
          const filters = {};
          const chain = {
            select() { return chain; },
            order() { return chain; },
            eq(key, value) { filters[key] = value; return chain; },
            range(start, end) {
              if (table !== 'patients' || filters.is_active !== true) throw Error('Consulta inesperada');
              return { data: patients.filter(p => p.organization_id === filters.organization_id).slice(start, end+1) };
            },
            then(resolve, reject) {
              if (table !== 'providers') return reject(Error(table));
              resolve({ data: orgs.map(o => ({ organization_id: o.id, full_name: o.name })) });
            }
          };
          return chain;
        },
        async rpc(name, args) {
          if (name === 'ars_catalog') return { data: ars };
          if (name !== 'search_patients') throw Error(name);
          window.pendingArgs = args;
          await new Promise(resolve => { window.releaseSearch = resolve; });
          return { data: patients.filter(p => p.organization_id === args.p_org && p.name.includes(args.p_q)) };
        }
      };
      const { render } = await import('/js/modules/pacientes.js');
      await render(document.querySelector('main'));
    }, data);
    const names = page.locator('tbody tr td:first-child button');
    const expected = org => data.patients.filter(p => p.organization_id === org.id).map(p => p.name);
    const [first, second, third] = data.orgs;
    assert.deepEqual(await names.allTextContents(), expected(first));
    await page.locator('#px-q').fill('QA 01');
    await page.getByRole('button', { name: 'Buscar', exact: true }).click();
    await page.waitForFunction(() => !!window.releaseSearch);
    assert.deepEqual(await page.evaluate(() => window.pendingArgs), { p_org: first.id, p_q: 'QA 01' });
    for (const org of [second, third, first]) {
      await page.locator('#px-org').selectOption(org.id);
      await page.getByText(expected(org)[0], { exact: true }).waitFor();
      assert.equal(await page.locator('#px-q').inputValue(), '');
      if (org === second) {
        await page.evaluate(() => {
          window.releaseSearch();
          return new Promise(resolve => requestAnimationFrame(() => resolve()));
        });
      }
      assert.deepEqual(await names.allTextContents(), expected(org));
    }
    assert.deepEqual(errors, []);
    await page.close();
    console.log('PASS', width, 'px · tres consultorios y respuesta tardía');
  }
} finally { await browser.close(); }
