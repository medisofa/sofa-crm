// Prueba de contrato del frontend. El navegador no sale del entorno simulado.
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
import { sample } from '../../scripts/qa-stage03.mjs';

const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = new URL('../../', import.meta.url);
const origin = 'http://127.0.0.1:54321';
const { orgs, claims, tariffs, patients } = sample('2028-03-01');
const providers = orgs.map((org, i) => ({ org, id: 'provider-' + i }));
const rows = {
  claim_status_history: claims.flatMap(c => c.history.map((step, i) => ({
    id: c.id + '-' + i, service_line_id: c.id, changed_at: step.date,
    from_status: c.history[i-1]?.status ?? null, to_status: step.status
  }))),
  v_claims: claims.map(c => {
    const rate = tariffs.find(t => t.id === c.tariff_id);
    return {
      id: c.id, folio: 'QA-' + c.id, organization_id: c.organization_id,
      provider_id: providers.find(p => p.org.id === c.organization_id).id,
      ars_id: rate.ars_id, patient_name: patients.find(p => p.id === c.patient_id).name,
      service_date: c.history[0].date, tariff_amount: rate.amount, claim_status: 'pagada'
    };
  }),
  v_tariffs_current: tariffs.map(t => ({
    organization_id: t.organization_id, ars_id: t.ars_id, amount: t.amount, description: t.service
  }))
};
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROME || '/usr/bin/chromium' });
try {
  const page = await browser.newPage({ serviceWorkers: 'block' });
  const errors = [];
  const requests = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
    const url = new URL(route.request().url());
    const path = url.pathname;
    if (url.origin !== origin || route.request().method() !== 'GET') {
      errors.push('Solicitud inesperada ' + path);
      return route.abort();
    }
    if (path === '/') return route.fulfill({ contentType: 'text/html',
      body: '<script src="/vendor/supabase-js-2.117.2.umd.js"></script>' });
    if (path === '/js/supabase.js') return route.fulfill({ contentType: 'text/javascript',
      body: `const client = window.supabase.createClient(location.origin, 'synthetic-only',
        {auth:{persistSession:false, autoRefreshToken:false, detectSessionInUrl:false}});
        export const sb = () => client;` });
    if (path.startsWith('/rest/v1/')) {
      const table = path.slice('/rest/v1/'.length);
      const filters = Object.fromEntries([...url.searchParams].filter(([,v]) => v.startsWith('eq.')));
      requests.push({ table, filters });
      const matches = rows[table].filter(r => Object.entries(filters).every(([k,v]) => r[k] === v.slice(3)));
      const order = url.searchParams.get('order');
      if (table === 'claim_status_history') requests.at(-1).order = order;
      for (const term of (order || '').split(',').reverse()) {
        const [field, direction] = term.split('.');
        matches.sort((a,b) => String(a[field]).localeCompare(String(b[field])) * (direction === 'desc' ? -1 : 1));
      }
      const start = Number(url.searchParams.get('offset'));
      const end = start + Number(url.searchParams.get('limit') ?? matches.length);
      const selected = url.searchParams.get('select').split(',').map(s => s.trim());
      const json = matches.slice(start, end).map(r => Object.fromEntries(
        Object.entries(r).filter(([key]) => selected.includes(key))));
      return route.fulfill({ json, headers: { 'content-range': '*/' + matches.length } });
    }
    if (!['/js/services/claims.js','/js/services/tariffs.js','/js/utils/constants.js',
      '/vendor/supabase-js-2.117.2.umd.js'].includes(path)) {
      errors.push(path);
      return route.abort();
    }
    return route.fulfill({ contentType: 'text/javascript', body: await readFile(new URL(path.slice(1), root)) });
  });
  await page.goto(origin);
  const query = async (provider, rate, pageIndex = 0, size = 25) => {
    const result = await page.evaluate(async args => {
      const { listClaims } = await import('/js/services/claims.js');
      const { listCurrentTariffs } = await import('/js/services/tariffs.js');
      return [await listClaims(args), await listCurrentTariffs(args)];
    }, { providerId: provider.id, orgId: provider.org.id, arsId: rate.ars_id, page: pageIndex, size });
    const ars_id = 'eq.' + rate.ars_id;
    assert.deepEqual(requests.splice(0), [
      {table: 'v_claims', filters: {provider_id: 'eq.' + provider.id, ars_id}},
      {table: 'v_tariffs_current', filters: {organization_id: 'eq.' + provider.org.id, ars_id}}
    ]);
    return result;
  };
  for (const [i, provider] of providers.entries()) {
    const rate = tariffs[i];
    const [lines, prices] = await query(provider, rate);
    const expected = claims.filter(c => c.organization_id === provider.org.id)
      .sort((a,b) => b.history[0].date.localeCompare(a.history[0].date));
    assert.deepEqual(lines.data.map(r => r.id), expected.map(c => c.id));
    assert.deepEqual(prices.data.map(t => t.amount), [rate.amount]);
    for (const line of lines.data) {
      const history = await page.evaluate(async id => {
        const { claimHistory } = await import('/js/services/claims.js');
        return claimHistory(id);
      }, line.id);
      assert.deepEqual(requests.splice(0), [{
        table: 'claim_status_history', filters: { service_line_id: 'eq.' + line.id },
        order: 'changed_at.desc,id.desc'
      }]);
      const steps = claims.find(c => c.id === line.id).history;
      assert.deepEqual(history.map(h => [h.changed_at, h.from_status, h.to_status]),
        steps.map((h,i) => [h.date, steps[i-1]?.status ?? null, h.status]).reverse());
      assert.equal(history[0].to_status, line.claim_status);
      assert.equal(line.organization_id, provider.org.id);
      assert.equal(line.tariff_amount, prices.data[0].amount);
    }
    const cross = await query(provider, tariffs[(i+1)%3]);
    assert.deepEqual(cross, [{data: [], count: 0}, {data: [], count: 0}]);
  }
  const [second, empty] = await query(providers[0], tariffs[0], 1, 1);
  assert.equal(second.count, 2);
  assert.deepEqual(second.data.map(r => r.id), [claims[0].id]);
  assert.deepEqual(empty, {data: [], count: 1});
  assert.deepEqual(errors, []);
  console.log('PASS · 5 reclamaciones, 20 eventos, 3 tarifas, filtros cruzados y paginación');
} finally { await browser.close(); }
