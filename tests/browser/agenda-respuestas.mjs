// Solo Chromium local. Opcionalmente recibe el JSON sintético de qa-stage03.mjs.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = new URL('../../', import.meta.url);
const sample = process.argv[2] && JSON.parse(await readFile(process.argv[2], 'utf8'));
if (sample) assert.equal(sample.synthetic, true);
const providers = ['A','B','C'].map((key, i) => {
  const org = sample?.orgs[i];
  const visit = sample?.appointments.find(a => a.organization_id === org.id);
  return {
    id: key, full_name: 'Médico QA ' + key, organization_id: org?.id || 'org-' + key,
    visit: visit?.id || 'visit-' + key,
    patient: sample ? sample.patients.find(p => p.id === visit.patient_id).name : 'Paciente QA ' + key
  };
});
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROME || '/usr/bin/chromium' });
try {
  for (const width of [360, 768, 1280]) {
    const page = await browser.newPage({ viewport: {width, height: 900}, timezoneId: 'America/Santo_Domingo' });
    const errors = [];
    page.setDefaultTimeout(5000);
    page.on('pageerror', e => errors.push(e.message));
    await page.route('**/*', async route => {
      const url = new URL(route.request().url());
      if (url.origin !== 'http://127.0.0.1:8881') return route.abort();
      const path = url.pathname;
      if (path === '/') return route.fulfill({ contentType: 'text/html', body: '<main></main>' });
      if (!path.startsWith('/js/')) return route.abort();
      const mocks = {
        '/js/supabase.js': 'export const sb = () => window.mockDB; export const supabase = null;',
        '/js/services/claims.js': 'export const captureProviders = async () => window.providers; export const activeArs = async () => [];'
      };
      return route.fulfill({ contentType: 'text/javascript', body: mocks[path] ?? await readFile(new URL(path.slice(1), root)) });
    });
    await page.clock.setFixedTime(new Date('2028-03-01T15:00:00Z'));
    await page.goto('http://127.0.0.1:8881/');
    await page.evaluate(async providers => {
      window.providers = providers;
      window.mockDB = {
        async rpc(name, {p_provider}) {
          if (name !== 'day_summary') throw Error(name);
          if (window.hold) {
            window.hold = false;
            await new Promise((resolve, reject) => {
              window.finish = fail => fail ? reject(Error('Error anterior QA')) : resolve();
            });
          }
          return { data: {
            appointments: {total: 1, atendida: 0, pendiente: 1, no_asistio: 0},
            ars_claims: {count: p_provider.charCodeAt(0)-64, claimed: 0},
            private: {count: 1, billed: 100, pending: 0}, collected: {total: 100}, unregistered: []
          } };
        },
        from(table) {
          const filters = {};
          const chain = {
            select() { return chain; }, order() { return chain; },
            eq(key, value) { filters[key] = value; return chain; },
            or(value) { filters.date = value.split(',')[0].split('.').at(-1); return chain; },
            then(resolve) {
              const p = providers.find(row => row.id === filters.provider_id);
              const date = filters.appointment_date || filters.date;
              const row = { id: p.visit, patient_name: p.patient + ' ' + date };
              if (table === 'appointments') Object.assign(row, { appointment_date: date, appointment_time: '09:00:00', status: 'confirmada', payer_type: 'privado' });
              else if (table === 'private_charges') Object.assign(row, { charge_date: date, folio: p.id, amount: 100, status: 'cobrado' });
              else throw Error(table);
              resolve({ data: [row] });
            }
          };
          return chain;
        }
      };
      const { render } = await import('/js/modules/agenda.js');
      await render(document.querySelector('main'), {role: 'client'});
    }, providers);
    const list = page.locator('#ag_list');
    const charges = page.locator('#ag_chg');
    const summary = page.locator('#ag_sum');
    const doctor = page.locator('#ag_p');
    const date = page.locator('#ag_d');
    const check = async i => {
      const text = providers[i].patient + ' ' + await date.inputValue();
      assert.ok((await list.innerText()).includes(text), 'Cita del médico y fecha vigentes');
      assert.ok((await charges.innerText()).includes(text), 'Cobro vigente');
      assert.ok((await summary.locator('dd').nth(1).innerText()).startsWith((i+1)+' ·'), 'Cuadre vigente');
    };
    await list.locator('[data-appt]').waitFor();
    await check(0);
    for (const mode of ['provider', 'date', 'error']) {
      await page.evaluate(() => { window.hold = true; window.finish = null; });
      if (mode === 'date') await date.fill('2028-03-02');
      else await doctor.selectOption('B');
      await page.waitForFunction(() => !!window.finish);
      const cleared = await page.locator('#ag_sum dd, #ag_chg [data-receipt]').count();
      if (mode === 'date') await date.fill('2028-03-03');
      else await doctor.selectOption('C');
      await list.locator('[data-appt]').waitFor();
      await check(2);
      await page.evaluate(fail => {
        window.finish(fail);
        return new Promise(resolve => requestAnimationFrame(() => resolve()));
      }, mode === 'error');
      await check(2);
      assert.equal(cleared, 0, 'No dejar cobros ni cuadre anteriores durante la carga');
    }
    // Un error de la selección vigente sí debe mostrarse y permitir otra consulta.
    await page.evaluate(() => { window.hold = true; window.finish = null; });
    await doctor.selectOption('A');
    await page.waitForFunction(() => !!window.finish);
    await page.evaluate(() => window.finish(true));
    await list.locator('.note.bad').waitFor();
    assert.equal(await page.locator('#ag_sum dd, #ag_chg [data-receipt], [data-appt]').count(), 0);
    await doctor.selectOption('B');
    await list.locator('[data-appt]').waitFor();
    await check(1);
    assert.deepEqual(errors, []);
    await page.close();
    console.log('PASS', width, 'px · médico, fecha y error tardío');
  }
} finally { await browser.close(); }
