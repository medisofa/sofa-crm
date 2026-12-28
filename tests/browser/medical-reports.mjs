/** Reportes con datos de ejemplo. Todas las solicitudes se interceptan localmente. */
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = new URL('../../', import.meta.url);
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'] });
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
    const u = new URL(route.request().url());
    if (u.hostname !== '127.0.0.1') return route.abort();
    if (u.pathname === '/') return route.fulfill({ contentType: 'text/html', body:
      '<!doctype html><html lang="es"><meta charset="utf-8">' +
      ['variables','components','app','iter18'].map(name => `<link rel="stylesheet" href="/css/${name}.css">`).join('') +
      '<main class="page" id="main"></main></html>' });
    if (u.pathname === '/js/supabase.js') return route.fulfill({ contentType: 'text/javascript', body: 'export const sb=()=>window.demo;' });
    const path = u.pathname.slice(1);
    if (!/^(js|css)\/[\w/.-]+\.(js|css)$/.test(path)) return route.abort();
    return route.fulfill({ contentType: path.endsWith('.js') ? 'text/javascript' : 'text/css', body: await readFile(new URL(path, root)) });
  });
  await page.goto('http://127.0.0.1:8091/');
  await page.evaluate(async () => {
    window.calls = [];
    window.demo = {
      from(table) {
        if (table !== 'organizations') throw Error(table);
        return { select(){return this;}, eq(){return this;}, order(){return { data:[{ id:'demo', legal_name:'Consultorio de ejemplo' }] };} };
      },
      async rpc(name, args) {
        calls.push({name,args});
        if (name === 'account_statement') return { data: { cash:{collected:186000,payments:23}, production:{claimed:240000,lines:120}, previous:{collected:155000}, glosas:{glosado:9600,rate_pct:4} } };
        if (name === 'collection_calendar') return { error:{message:'Sin conexión'} };
        if (name === 'glosa_analytics') return { data: { totals:{}, rates:window.rates, by_reason:[], by_ars:[], by_auditor:[] } };
        if (name !== 'profitability') throw Error(name);
        if (args.p_group === 'provider') return {error:{message:'Consulta de ejemplo no disponible'}};
        return { data: { group:args.p_group, totals:{lines:120,claimed:240000,paid:120000,glosado:2400*(window.rate ?? 4),glosa_rate_pct:window.rate ?? 4},
          rows:[60,36,24].map((lines,i)=>({ars:['ARS Norte','ARS Central','ARS Sur'][i],procedure:['Consulta','Sonografía','Evaluación'][i],lines,claimed:lines*2000,paid:window.missingPaid ? null : [90000,30000,0][i],avg_ticket:2000})) } };
      }
    };
    window.showReport = async (route,role='client') => (await import('/js/modules/'+route+'.js')).render(document.querySelector('main'),{role});
    await showReport('mi-dinero');
  });
  assert.match(await page.locator('.mr-month').innerText(), /186,000/);
  assert.match(await page.locator('main').innerText(), /calendario de cobros no está disponible/);
  assert.equal(await page.locator('.md-hero-ok').count(), 0);
  assert.equal(await page.locator('.mr-nav a').count(), 2);
  if (process.env.SOFA_SHOTS) await page.screenshot({ path:process.env.SOFA_SHOTS+'/finanzas.png',fullPage:true });
  await page.evaluate(() => showReport('mi-productividad'));
  assert.equal(await page.getByText(/Riesgo de glosa/).count(),0);
  assert.equal(await page.locator('progress').count(), 3);
  assert.equal(await page.locator('progress').first().evaluate(p=>p.position), .5);
  if (process.env.SOFA_REPORT_SHOT) await page.screenshot({path: process.env.SOFA_REPORT_SHOT});
  for (const width of [320,390,1280]) {
    await page.setViewportSize({width,height:844});
    assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth), 'Ancho '+width);
  }
  for (const [rate, risk] of [[15,null],[16,'medio'],[25,'medio'],[26,'alto']]) {
    await page.evaluate(async rate=>{window.rate=rate;await showReport('mi-productividad');},rate);
    const badge=page.getByText(/Riesgo de glosa/);
    if (risk) assert.ok((await badge.innerText()).includes(risk));
    else assert.equal(await badge.count(),0);
  }
  await page.getByLabel('Agrupar por').selectOption('procedimiento');
  await page.getByText('Sonografía').first().waitFor();
  const collected = page.getByRole('region',{name:'Cobrado por procedimiento'});
  assert.equal(await page.evaluate(()=>calls.at(-1).args.p_group),'procedimiento');
  assert.match(await collected.innerText(),/90,000/);
  assert.deepEqual(await collected.locator('progress').evaluateAll(bars=>bars.map(b=>b.position)),[.75,.25,0]);
  await page.evaluate(()=>{ window.missingPaid=true; });
  await page.getByLabel('Agrupar por').selectOption('ars');
  await page.getByLabel('Agrupar por').selectOption('procedimiento');
  assert.equal(await collected.count(),0);
  await page.getByLabel('Agrupar por').selectOption('provider');
  await page.getByRole('alert').waitFor();
  assert.equal(await page.locator('progress').count(), 0);
  assert.ok(await page.getByRole('button',{name:/Imprimir/}).isDisabled());
  await page.evaluate(()=>showReport('mi-productividad','capturer'));
  assert.equal(await page.locator('.mr-nav').count(),0);
  for (const [glosa, recovery, level, recovered] of [
    [50,75,'alto','alta'],[4,49,'normal','baja'],[15,50,'normal','media'],[25,70,'medio','alta'],[0,0,'normal','baja']
  ]) {
    await page.evaluate(async ([glosa_pct,recuperacion_pct])=>{
      window.rates={glosa_pct,recuperacion_pct};
      await showReport('analitica-glosas');
    },[glosa,recovery]);
    assert.equal(await page.getByText('Riesgo de glosa: '+level,{exact:true}).count(),1);
    assert.equal(await page.getByText('Recuperación: '+recovered,{exact:true}).count(),1);
    assert.deepEqual(await page.locator('progress').evaluateAll(bars=>bars.map(b=>b.position)),[glosa/100,recovery/100]);
  }
  await page.evaluate(async()=>{window.rates={glosa_pct:null,recuperacion_pct:null};await showReport('analitica-glosas');});
  assert.equal(await page.locator('progress').count(),0);
  assert.equal(await page.getByText(/Riesgo de glosa/).count(),0);
  assert.deepEqual(errors,[]);
  console.log('PASS: navegación de reportes, resumen sin calendario, cobros por procedimiento, porcentajes de glosas, impresión y anchos.');
} finally { await browser.close(); }
