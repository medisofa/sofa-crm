// Isolated browser test: every request is intercepted and all records are synthetic.
import { readFile, mkdir } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import assert from 'node:assert/strict';
const { chromium } = await import(process.env.SOFA_PLAYWRIGHT_MODULE || 'playwright');
const root = fileURLToPath(new URL('../../', import.meta.url));
const shots = process.env.SOFA_SHOTS;
if (shots) await mkdir(shots, { recursive: true });
const browser = await chromium.launch({ executablePath: process.env.SOFA_CHROMIUM || '/usr/bin/chromium', args: ['--no-sandbox'] });
try {
 for (const role of ['capturer', 'client']) for (const [size, viewport] of [['escritorio', {width:1366,height:900}], ['movil', {width:390,height:844}], ['compacto', {width:320,height:720}], ['tableta', {width:768,height:1024}]]) {
  const page = await browser.newPage({ viewport });
  const errors = []; page.on('pageerror', e => errors.push(e.message));
  await page.route('**/*', async route => {
   const u = new URL(route.request().url());
   if (u.hostname !== '127.0.0.1') return route.abort();
   if (u.pathname === '/preview.html') return route.fulfill({contentType:'text/html',body:'<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><main class="page"></main></html>'});
   if (u.pathname === '/js/supabase.js') return route.fulfill({contentType:'text/javascript',body:'export const sb=()=>window.mockDB; export const supabase=null;'});
   if (u.pathname === '/js/services/claims.js') return route.fulfill({contentType:'text/javascript',body:'export const captureProviders=async()=>window.providers; export const activeArs=async()=>[];'});
   try {
    let body = await readFile(root + u.pathname);
    if (u.pathname === '/js/utils/agenda-navigation.js') body = body.toString().replace('AGENDA_WORKSPACE_ENABLED = false', 'AGENDA_WORKSPACE_ENABLED = true');
    return route.fulfill({body,contentType:u.pathname.endsWith('.js')?'text/javascript':u.pathname.endsWith('.css')?'text/css':'text/plain'});
   } catch { return route.fulfill({status:404,body:'Missing'}); }
  });
  await page.goto('http://127.0.0.1:8881/preview.html');
  await page.evaluate(async role => {
   window.ctx={role,session:{user:{id:'user-a'}},membership:{organization_id:'org-a'}};
   window.providers=[{id:'p1',full_name:'Dra. Ana Ejemplo',organization_id:'org-a',organizations:{legal_name:'Consultorio ficticio'}},{id:'p2',full_name:'Dr. Bruno Ejemplo',organization_id:'org-a',organizations:{legal_name:'Consultorio ficticio'}},{id:'p3',full_name:'Dra. Carla Ejemplo',organization_id:'org-z',organizations:{legal_name:'Otro consultorio ficticio'}}];
   window.calls=[];
   const appointments=[{id:'synthetic-done',appointment_date:'2026-12-14',appointment_time:'09:00:00',patient_name:'Paciente ficticio atendido',payer_type:'privado',status:'atendida'},{id:'synthetic-active',appointment_date:'2026-12-14',appointment_time:'09:30:00',patient_name:'Paciente ficticio en consulta',payer_type:'privado',status:'en_consulta'}];
   window.mockDB={rpc(name,args){calls.push({name,args});const data=name==='my_agenda_scopes'?{centers_by_provider:{p1:[{id:'c1',name:'Centro ficticio'}],p2:[{id:'c2',name:'Centro ficticio 2'}],p3:[{id:'c1',name:'Centro ficticio'},{id:'c2',name:'Centro ficticio 2'}]},reception:[{id:'c1',name:'Centro ficticio'},{id:'c2',name:'Centro ficticio 2'}]}:name==='agenda_week'?{schedule:[],appointments:[],busy:[]}:name==='day_summary'?{appointments:{total:2,atendida:1,no_asistio:0,pendiente:1},ars_claims:{count:0,claimed:0},private:{count:0,billed:0,pending:0},collected:{total:0},unregistered:[]}:name==='reception_day'?{providers:[{id:'p2',full_name:'Dr. Bruno Ejemplo',schedule:[{start:'08:00',end:'12:00',slot_min:30}],busy:[],appointments:[{id:'synthetic-arrival',patient_name:'Paciente ficticio recepción',time:'09:00',duration_min:30,status:'confirmada',payer_type:'privado'}]}]}:name==='flow_board'?[{id:'synthetic-absent',patient:'Paciente ficticio ausente',doctor:'Dr. Bruno Ejemplo',provider_id:'p2',status:'no_asistio'},{id:'synthetic-other',patient:'Otro paciente ficticio',doctor:'Dra. Ana Ejemplo',provider_id:'p1',status:'programada'}]:[];return Promise.resolve({data,error:null});},from(table){const q=new Proxy({},{get:(_,k)=>k==='then'?(ok,ko)=>Promise.resolve({data:table==='appointments'?appointments:[],error:null}).then(ok,ko):()=>q});return q;}};
   window.show=async route=>{const old=document.querySelector('main');const main=document.createElement('main');main.className='page';old.replaceWith(main);const mod=await import('/js/modules/'+route+'.js');await mod.render(main,ctx);};
   await show('agenda');
  },role);
  await page.locator('#ag_d').waitFor();
  if (role === 'client' && size === 'escritorio') {
   const menu = await page.evaluate(async()=> (await import('/js/utils/permissions.js')).visibleNav('client',true).map(g=>g.items.map(i=>i.route)));
   assert.deepEqual(menu[0],['mi-panel','agenda','pacientes','captura','historia-clinica','hospitalizacion','mi-productividad','mi-ficha','perfil']);
  }
  if (role === 'capturer' && size === 'escritorio') {
   const menu = await page.evaluate(async()=> (await import('/js/utils/permissions.js')).visibleNav('capturer',true).map(g=>({group:g.group,routes:g.items.map(i=>i.route)})));
   assert.deepEqual(menu[0].routes,['agenda','pacientes','captura','reclamaciones','documentos-consultorio','autoentrenamiento','perfil']);
   const results=await page.evaluate(async()=>{
    const {resolve}=await import('/js/router.js');
    const roles=['super_admin','admin','operations','billing','glosas','assistant','auditor','client','capturer','asistente','prospect'];
    const routes=['agenda','agenda-semana','recepcion','flujo-pacientes'];
    const results={};
    for(const role of roles){results[role]={};for(const route of routes){location.hash=`#/${route}`;results[role][route]=(await resolve(role)).kind;}}
    results.secretaryRestricted={};
    for(const route of ['radicaciones','pagos','glosas','conciliacion','honorarios','dashboard','historia-clinica','firmar-encuentro','usuarios','parametros']){location.hash=`#/${route}`;results.secretaryRestricted[route]=(await resolve('capturer')).kind;}
    return results;
   });
   const expected={super_admin:['agenda','agenda-semana','recepcion','flujo-pacientes'],admin:['agenda','agenda-semana','recepcion','flujo-pacientes'],operations:[],billing:[],glosas:[],assistant:[],auditor:[],client:['agenda','agenda-semana','flujo-pacientes'],capturer:['agenda','agenda-semana','recepcion','flujo-pacientes'],asistente:['flujo-pacientes'],prospect:[]};
   for(const [route,kind] of Object.entries(results.secretaryRestricted)) assert.equal(kind,'forbidden',`secretaria: ${route}`);
   delete results.secretaryRestricted;
   for(const [r,routes] of Object.entries(results)) for(const [route,kind] of Object.entries(routes)) assert.equal(kind,expected[r].includes(route)?'module':'forbidden',`${r}: ${route}`);
  }
  assert.equal(await page.locator('nav[aria-label="Vistas de agenda"] a').count(),role === 'capturer' ? 4 : 3);
  assert.equal(await page.locator('a[href="#/agenda-semana"]').count(),1);
  assert.equal(await page.locator('nav[aria-label="Vistas de agenda"] [aria-current="page"]').count(),1);
  const navLinks=page.locator('nav[aria-label="Vistas de agenda"] a');
  for(const link of await navLinks.all()) { const box=await link.boundingBox(); assert.ok(box.height>=44,`target height ${box.height}`); }
  await navLinks.first().focus(); await page.keyboard.press('Tab');
  assert.equal(await page.evaluate(()=>document.activeElement?.getAttribute('href')),'#/agenda-semana');
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,'Sin desbordamiento horizontal');
  await page.locator('[data-appt="synthetic-done"]').waitFor();
  const maySign=await page.evaluate(async()=> (await import('/js/utils/permissions.js')).canOpen('#/firmar-encuentro',ctx.role));
  if (role === 'capturer') assert.equal(maySign,false);
  assert.equal(await page.locator('[data-appt="synthetic-done"] a[href^="#/firmar-encuentro/"]').count(),maySign?1:0);
  assert.equal(await page.locator('[data-appt="synthetic-active"] a[href^="#/firmar-encuentro/"]').count(),maySign?1:0);
  await page.locator('#ag_p').selectOption('p2'); await page.locator('#ag_d').fill('2026-12-14');
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,role+' '+size+' '+await page.locator('h2').first().innerText());
  if(shots) await page.screenshot({path:`${shots}/${role}-agenda-${size}.png`,fullPage:true});
  if(viewport.width<=700){
   assert.equal(await page.locator('.ag-row[data-appt]').first().getAttribute('data-appt'),'synthetic-active');
   for(const id of ['ag_sum','ag_chg']){
    const toggle=page.locator('button[aria-controls="'+id+'"]');
    assert.equal(await page.locator('#'+id).isVisible(),false);
    await toggle.click();
    await page.locator('#'+id).waitFor();
    await toggle.click();
   }
   await page.locator('#ag_next').click();
   assert.equal(await page.locator('#ag_d').inputValue(),'2026-12-15');
   await page.locator('#ag_prev').click();
   assert.equal(await page.locator('#ag_d').inputValue(),'2026-12-14');
  }
  // Respuestas invertidas: nunca presentar las citas del filtro anterior bajo el nuevo médico.
  await page.evaluate(() => {
   window.originalFrom=mockDB.from; window.pendingAppointments=[];
   mockDB.from=(table)=>{let provider='';const q=new Proxy({}, {get:(_,key)=>key==='then'?(ok,fail)=>{
    if(table!=='appointments') return Promise.resolve({data:[],error:null}).then(ok,fail);
    return new Promise(resolve=>pendingAppointments.push({provider,resolve})).then(ok,fail);
   }:key==='eq'?(column,value)=>{if(column==='provider_id') provider=value;return q;}:()=>q});return q;};
   const select=document.querySelector('#ag_p');
   select.value='p1';select.dispatchEvent(new Event('change',{bubbles:true}));
   select.value='p2';select.dispatchEvent(new Event('change',{bubbles:true}));
  });
  await page.waitForFunction(()=>pendingAppointments.length===2);
  await page.evaluate(()=>pendingAppointments[1].resolve({data:[{id:'new',patient_name:'Paciente nuevo ficticio',appointment_time:'09:00',payer_type:'privado',status:'programada'}],error:null}));
  await page.getByText('Paciente nuevo ficticio').waitFor();
  await page.evaluate(()=>pendingAppointments[0].resolve({data:[{id:'old',patient_name:'Paciente anterior ficticio',appointment_time:'09:00',payer_type:'privado',status:'programada'}],error:null}));
  await page.waitForTimeout(50);
  assert.equal(await page.getByText('Paciente anterior ficticio').count(),0);
  assert.equal(await page.getByText('Paciente nuevo ficticio').count(),1);
  await page.evaluate(()=>{mockDB.from=originalFrom;});
  await page.evaluate(()=>show('agenda-semana'));
  await page.locator('#wk_p').waitFor();
  assert.equal(await page.locator('a[href="#/agenda"]').count(),1);
  assert.equal(await page.locator('nav[aria-label="Vistas de agenda"] [aria-current="page"]').getAttribute('href'),'#/agenda-semana');
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,role+' '+size+' '+await page.locator('h2').first().innerText());
  await page.locator('.wk-no-schedule').waitFor();
  assert.equal(await page.locator('.wk-kpi b').nth(1).innerText(),'—');
  if(shots) await page.screenshot({path:`${shots}/${role}-semana-${size}.png`,fullPage:true});
  assert.equal(await page.locator('#wk_p').inputValue(),'p2'); assert.equal(await page.locator('#wk_c').inputValue(),'c2');
  assert.ok(await page.evaluate(()=>calls.some(c=>c.name==='agenda_week' && c.args.p_from==='2026-12-14')));
  if (role === 'capturer') {
   await page.evaluate(()=>show('recepcion')); await page.locator('#rc_d').waitFor();
   assert.equal(await page.locator('#rc_c').inputValue(),'c2'); assert.equal(await page.locator('#rc_d').inputValue(),'2026-12-14');
   await page.getByText('Paciente ficticio recepción').waitFor();
   const geometry=await page.locator('[data-id="synthetic-arrival"][data-st="en_espera"]').evaluate(button=>{const card=button.closest('.wk-ap'),name=card.querySelector('b');const b=button.getBoundingClientRect(),n=name.getBoundingClientRect(),c=card.getBoundingClientRect();return {nameHeight:n.height,buttonBottom:b.bottom,cardBottom:c.bottom};});
   assert.ok(geometry.nameHeight>0 && geometry.buttonBottom<=geometry.cardBottom,JSON.stringify(geometry));
   assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,role+' '+size+' '+await page.locator('h2').first().innerText());
  if(shots) await page.screenshot({path:`${shots}/${role}-recepcion-${size}.png`,fullPage:true});
   if(viewport.width<=700){
    const toggle=page.locator('#rc_toggle');
    await toggle.click();
    await page.locator('#rc_visits[role="grid"]').waitFor();
    await toggle.click();
    await page.locator('#rc_visits.rc-list').waitFor();
   }
   await page.locator('[data-id="synthetic-arrival"][data-st="en_espera"]').click();
   await page.waitForFunction(()=>calls.some(c=>c.name==='set_appointment_status' && c.args.p_id==='synthetic-arrival' && c.args.p_status==='en_espera'));
  }
  await page.evaluate(()=>show('flujo-pacientes')); await page.locator('#fp-date').waitFor({state:'attached'});
  assert.equal(await page.locator('#fp-date').inputValue(),'2026-12-14');
  assert.equal(await page.locator('#fp-provider').inputValue(),'p2');
  await page.getByText('Paciente ficticio ausente').waitFor();
  assert.equal(await page.getByText('Otro paciente ficticio').count(),0);
  const filterToggle=page.locator('#fp-filter-toggle');
  if(await filterToggle.isVisible()){
   assert.equal(await filterToggle.getAttribute('aria-expanded'),'false');
   assert.ok((await page.getByText('Paciente ficticio ausente').boundingBox()).y < viewport.height);
   await filterToggle.click();
  }
  await page.locator('#fp-provider').selectOption('p1');
  await page.getByText('Otro paciente ficticio').waitFor();
  assert.equal(await page.getByText('Paciente ficticio ausente').count(),0);
  await page.locator('#fp-provider').selectOption('');
  assert.equal(await page.getByText('Paciente ficticio ausente').count(),1);
  assert.equal(await page.getByText('Otro paciente ficticio').count(),1);
  await page.locator('#fp-provider').selectOption('p2');
  assert.equal(await page.locator('.flow-no-asistio button').count(),0);
  if(await filterToggle.isVisible()) await filterToggle.click();
  assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,role+' '+size+' '+await page.locator('h2').first().innerText());
  if(shots) await page.screenshot({path:`${shots}/${role}-flujo-${size}.png`,fullPage:true});
  if(await filterToggle.isVisible()) await filterToggle.click();
  await page.locator('#fp-org').selectOption('org-z');
  await page.waitForFunction(() => document.querySelector('#fp-updated')?.textContent.startsWith('Actualizado a las'));
  assert.equal(await page.locator('#fp-provider').inputValue(),'');
  assert.deepEqual(await page.locator('#fp-provider option').evaluateAll(options=>options.map(option=>option.value)),['','p3']);
  assert.equal(await page.getByText('Paciente ficticio ausente').count(),0);
  assert.equal(await page.getByText('Otro paciente ficticio').count(),0);
  if (role === 'capturer') {
   await page.evaluate(()=>show('recepcion')); await page.locator('#rc_c').waitFor();
   assert.equal(await page.locator('#rc_c').inputValue(),'c1','Recepción descarta el centro anterior al cambiar de consultorio');
  } else {
   await page.evaluate(()=>show('agenda-semana')); await page.locator('#wk_c').waitFor();
   assert.equal(await page.locator('#wk_c').inputValue(),'c1','Semana descarta el centro anterior al cambiar de consultorio');
  }
  await page.evaluate(()=>show('agenda')); await page.locator('#ag_d').waitFor();
  assert.ok(await page.getByText('Dra. Carla Ejemplo').isVisible());
  assert.equal(await page.locator('#ag_p').count(),0);
  await page.evaluate(async()=>{ctx.session.user.id='user-b';await show('agenda');}); await page.locator('#ag_d').waitFor();
  assert.equal(await page.locator('#ag_p').inputValue(),'p1'); assert.notEqual(await page.locator('#ag_d').inputValue(),'2026-12-14');
  await page.locator('#ag_p').selectOption('p2');
  await page.evaluate(async()=>{ctx.membership.organization_id='org-b';await show('agenda');}); await page.locator('#ag_p').waitFor();
  assert.equal(await page.locator('#ag_p').inputValue(),'p1');
  // Cambiar de ámbito en otra vista y regresar no revive selecciones antiguas de Agenda.
  await page.locator('#ag_p').selectOption('p2');
  await page.evaluate(async()=>{ctx.session.user.id='user-c';await show('flujo-pacientes');}); await page.locator('#fp-date').waitFor({state:'attached'});
  await page.evaluate(async()=>{ctx.session.user.id='user-b';await show('flujo-pacientes');}); await page.locator('#fp-date').waitFor({state:'attached'});
  await page.evaluate(()=>show('agenda')); await page.locator('#ag_p').waitFor();
  assert.equal(await page.locator('#ag_p').inputValue(),'p1');
  assert.deepEqual(errors,[]); await page.close();
 }
 console.log('PASS: synthetic secretary and doctor views, shared selection and identity resets on desktop/mobile.');
} finally { await browser.close(); }
