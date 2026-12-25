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
  await page.evaluate(() => {
    window.calls = [];
    window.mockDB = {
      from(table) {
        if (table !== 'organizations') throw Error(table);
        return {
          select() { return this; }, eq() { return this; },
          order() { return { data: ['a','b'].map(id => ({ id, legal_name: 'QA ' + id })) }; }
        };
      },
      async rpc(name, args) {
        window.calls.push({ name, args });
        const plan = { name: 'Plan ' + args.p_org, starts_on: '2026-01-01' };
        const invoice = { number: 'QA-' + (args.p_org || args.p_invoice), id: args.p_org, period_start: '2026-01-01', period_end: '2026-01-31', total: 100, balance: 50 };
        const fixtures = {
          my_plan_usage: { plan, limits: [], providers: [], features: [], month: '2026-01' },
          my_subscription: { plan, subscription: { state: 'activa' }, invoices: [invoice], exports: [], fiscal_notice: 'QA' },
          sub_invoice_detail: { ...invoice, org_name: 'Centro ' + args.p_invoice, lines: [], payments: [] },
          client_account: { contracts: [], invoices: [{ ...invoice, folio: 'F-QA' }], summary: { balance: 50, overdue: 0, open_cases: 0 }, services: [], providers: [], cases: [] },
          sub_cancel_request: { message: 'Confirmación QA' },
          client_account_detail: { payments: [], activity: [] },
          ecf_client_status: { status: 'listo', steps: [] }
        };
        if (!(name in fixtures)) throw Error(name);
        if (window.delayQA === name) {
          window.delayQA = null;
          const fail = await new Promise(resolve => { window.releaseQA = resolve; });
          if (fail) return { error: { message: 'Error previo QA' } };
        }
        return { data: fixtures[name] };
      }
    };
  });
  const render = (name, ctx) => page.evaluate(async ([moduleName, context]) => {
    const mod = await import('/js/modules/' + moduleName + '.js');
    await mod.render(document.querySelector('main'), context);
  }, [name, ctx]);
  const defer = name => page.evaluate(n => { window.delayQA = n; }, name);
  const release = fail => page.evaluate(async flag => {
    window.releaseQA(flag);
    delete window.releaseQA;
    await new Promise(requestAnimationFrame);
  }, fail);
  for (const [name, selector, rpc] of [['mi-plan', '#mp-org', 'my_plan_usage'], ['suscripcion', '#su-org', 'my_subscription']]) {
    await render(name, { role: 'admin' });
    for (const fail of [false, true]) {
      await defer(rpc);
      await page.selectOption(selector, 'a');
      await page.waitForFunction(() => !!window.releaseQA);
      await page.selectOption(selector, 'b');
      await page.getByText('Plan b', { exact: true }).waitFor();
      await release(fail);
      assert.equal(await page.locator('h3').first().textContent(), 'Plan b', name);
      assert.equal(await page.getByText('Error previo QA').count(), 0);
    }
  }
  await page.selectOption('#su-org', 'a');
  await page.getByText('Plan a', { exact: true }).waitFor();
  await defer('sub_invoice_detail');
  await page.getByRole('button', { name: 'Ver la pre-factura QA-a' }).click();
  await page.waitForFunction(() => !!window.releaseQA);
  await page.selectOption('#su-org', 'b');
  await page.getByText('Plan b', { exact: true }).waitFor();
  await release(false);
  assert.equal(await page.locator('.su-detail').count(), 0);
  await page.getByRole('button', { name: 'Ver la pre-factura QA-b' }).click();
  await page.locator('.su-detail').waitFor();
  assert.match(await page.locator('.su-detail').innerText(), /Centro b/);
  await defer('sub_cancel_request');
  await page.getByText('Cancelar la suscripción', { exact: true }).click();
  page.once('dialog', dialog => dialog.accept());
  await page.getByRole('button', { name: 'Pedir la cancelación a fin de mes' }).click();
  await page.waitForFunction(() => !!window.releaseQA);
  await page.selectOption('#su-org', 'a');
  await page.getByText('Plan a', { exact: true }).waitFor();
  await release(false);
  assert.equal(await page.getByText('Confirmación QA').count(), 0);
  assert.equal(await page.locator('.su-detail').count(), 0);
  assert.deepEqual(await page.evaluate(() => calls.filter(c => c.name === 'sub_cancel_request').map(c => c.args.p_org)), ['b']);
  await render('mi-cuenta-sofa', { role: 'client', membership: { organization_id: 'b' } });
  await page.getByText('F-QA', { exact: true }).waitFor();
  assert.deepEqual(await page.evaluate(() => calls.filter(c => c.name === 'client_account').map(c => c.args.p_org)), ['b']);
  assert.deepEqual(errors, []);
  console.log('PASS: selección de plan, suscripción, detalle tardío y cuenta del consultorio');
} finally { await browser.close(); }
