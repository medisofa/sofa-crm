import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {chromium}=await import(process.env.SOFA_PLAYWRIGHT_MODULE||'playwright');
const root=new URL('../../',import.meta.url);
const browser=await chromium.launch({executablePath:'/usr/bin/chromium',args:['--no-sandbox']});
try{
 const page=await browser.newPage({locale:'es-DO'}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 page.setDefaultTimeout(4000);
 await page.route('**/*',async route=>{
  const p=new URL(route.request().url()).pathname;
  const mocks={
   '/':'<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><main></main>',
   '/js/supabase.js':`export const sb=()=>({from(table){if(table!=='service_lines') throw Error('Tabla inesperada');return {update(data){
    const filters={};return {eq(k,v){filters[k]=v;return this},select(){return this},async maybeSingle(){
     if(Object.entries(filters).some(([k,v])=>window.line[k]!==v))return {data:null};
     window.changes.push({data,filters});Object.assign(window.line,data);return {data:window.line};
    }};}}}});`,
   '/js/modules/dossier-card.js':'export function renderDossier(){}',
   '/js/services/claim-agent-runner.js':'export async function runClaimPreaudit(){return {checks:[]};}',
   '/js/utils/diag-log.js':'export function logDiag(){}',
   '/js/services/catalog.js':'export async function listArs(){return [];}',
   '/js/services/claims.js':`export async function getClaim(){return {...window.line,folio:'REC-QA',service_name:'Consulta',claimed:window.line.quantity*window.line.unit_amount,provider_name:'Médico ficticio',ars_name:'ARS ficticia',contracted:true,tariff_amount:850};}
    export const claimHistory=async()=>[],claimAudits=async()=>[],claimDiscrepancies=async()=>[],claimChecks=async()=>null,claimLocations=async()=>[],claimTransitions=async()=>[],claimPaymentLines=async()=>[],claimGlosaItems=async()=>[],claimTimeline=async()=>[],claimResubmissions=async()=>[];
    export const recheckContract=async()=>{},resubmitClaims=async()=>{};`,
   '/js/services/submissions.js':`export const profileNames=async()=>({}),getSubmission=async()=>window.sub,getLine=async()=>({...window.line});
    export const newSubmission=async()=>{},activeProviders=async()=>[],providerCodes=async()=>[],importLines=async()=>{},setLineCheck=async()=>{},addLine=async()=>{};
    export async function procedureOptions(){return {procs:[{id:'proc',description:'Consulta',internal_code:'P01'}],tariffs:[{procedure_id:'proc',amount:850,valid_during:'[2026-01-01,)'}]};}
    export const lookupTariff=async()=>({amount:850,scope:'contractual'}),checkDuplicate=async()=>window.dup?[{service_line_id:'otro'}]:[];
    export async function updateLine(id,v){window.editCalls.push({id,...v});if(window.failSave)throw new Error('No se pudo guardar');Object.assign(window.line,v,{unit_amount:Number(v.unit_amount),quantity:Number(v.quantity)});return {id};}`
  };
  // Los servicios simulados completan, como funciones vacías, lo que el servicio real exporta y la prueba no usa.
  for(const m of ['/js/services/claims.js','/js/services/submissions.js'])if(p===m){
   const reales=[...(await readFile(new URL(m.slice(1),root),'utf8')).matchAll(/^export (?:async )?(?:function|const) (\w+)/gm)].map(x=>x[1]);
   const faltan=reales.filter(n=>!new RegExp(`\\b(function|const) ${n}\\b|[,;] ?${n}=`).test(mocks[m]));
   return route.fulfill({contentType:'text/javascript',body:mocks[m]+'\n'+faltan.map(n=>`export const ${n}=async()=>[];`).join('\n')});
  }
  if(p in mocks)return route.fulfill({contentType:p==='/'?'text/html':'text/javascript',body:mocks[p]});
  try{return route.fulfill({contentType:p.endsWith('.css')?'text/css':'text/javascript',body:await readFile(new URL(p.slice(1),root))});}catch{return route.fulfill({status:404,body:'missing'});}
 });
 await page.goto('http://127.0.0.1:8881/');
 await page.evaluate(async()=>{window.line={id:'line',submission_id:'sub',claim_status:'capturada',service_date:'2026-10-19',patient_name:'Paciente ficticio',member_number:'1234567',authorization_number:'AUT123',procedure_id:'proc',quantity:1,unit_amount:750,notes:'Notas originales'};window.sub={id:'sub',status:'borrador',period:'2026-10-01',ars_id:'ars',ars_name:'ARS ficticia',provider_id:'provider',organization_id:'org'};window.editCalls=[];const m=await import('/js/modules/claim.js');window.show=async(role='admin',viewAs=null)=>m.render(document.querySelector('main'),{arg:'line',role,viewAs,setTitle(){}});await show();});
 await page.getByRole('button',{name:'Editar servicio, cantidad y monto',exact:true}).click();
 await page.locator('dialog').waitFor();assert.equal(await page.locator('[name=unit_amount]').inputValue(),'750');
 await page.locator('[name=unit_amount]').fill('850');await page.getByRole('button',{name:'Cancelar',exact:true}).click();
 assert.equal(await page.evaluate(()=>line.unit_amount),750);
 await page.getByRole('button',{name:'Editar servicio, cantidad y monto',exact:true}).click();
 await page.locator('[name=unit_amount]').fill('850');await page.locator('[name=quantity]').fill('0');
 await page.getByRole('button',{name:'Guardar cambios',exact:true}).click();assert.equal(await page.locator('[name=quantity]').getAttribute('aria-invalid'),'true');
 await page.locator('[name=quantity]').fill('2');await page.evaluate(()=>failSave=true);
 await page.getByRole('button',{name:'Guardar cambios',exact:true}).click();await page.getByRole('alert').waitFor();assert.equal(await page.locator('[name=unit_amount]').inputValue(),'850');
 await page.evaluate(()=>failSave=false);await page.getByRole('button',{name:'Guardar cambios',exact:true}).click();await page.locator('dialog').waitFor({state:'detached'});
 await page.waitForFunction(()=>document.querySelector('main').textContent.includes('1,700'));
 assert.equal(await page.evaluate(()=>line.notes),'Notas originales');assert.equal(await page.evaluate(()=>line.id),'line');
 for(const status of ['radicada','pagada','validada']){await page.evaluate(async status=>{line.claim_status=status;await show();},status);assert.equal(await page.locator('[data-edit-claim]').count(),0);}
 await page.evaluate(async()=>{line.claim_status='capturada';sub.status='radicada';await show();});assert.equal(await page.locator('[data-edit-claim]').count(),0);
 await page.evaluate(async()=>{sub.status='borrador';await show('auditor');});assert.equal(await page.locator('[data-edit-claim]').count(),0);
 await page.evaluate(()=>show('client'));assert.equal(await page.locator('[data-edit-claim]').count(),2);
 // 26/11: la secretaria corrige solo en estados de captura y no tiene cómo borrar.
 await page.evaluate(async()=>{line.claim_status='capturada';await show('capturer');});assert.equal(await page.locator('[data-edit-claim]').count(),2);
 assert.equal(await page.getByRole('button',{name:/Eliminar|Borrar|Quitar/}).count(),0);
 const antes=await page.evaluate(()=>editCalls.length);
 await page.getByRole('button',{name:'Editar servicio, cantidad y monto',exact:true}).click();
 await page.locator('[name=quantity]').fill('3');await page.getByRole('button',{name:'Guardar cambios',exact:true}).click();
 await page.locator('dialog').waitFor({state:'detached'});assert.equal(await page.evaluate(()=>editCalls.length),antes+1);
 for(const estado of ['retirada','validada','radicada']){await page.evaluate(async estado=>{line.claim_status=estado;await show('capturer');},estado);assert.equal(await page.locator('[data-edit-claim]').count(),0,estado);}
 await page.evaluate(async()=>{window.changes=[];line.claim_status='capturada';sub.status='borrador';await show();});
 const openDate=page.locator('#editServiceDate'), input=page.locator('#serviceDateCorrection');
 const submit=page.locator('dialog form [type=submit]');
 await openDate.click();
 await input.fill('2026-10-19');await submit.click();
 assert.equal(await input.getAttribute('aria-invalid'),'true');
 await input.fill('2099-10-20');await submit.click();
 assert.equal(await input.getAttribute('aria-invalid'),'true');
 await input.fill('2026-09-10');await submit.click();
 assert.ok(await page.locator('#dateRequest').isVisible());
 await input.fill('2026-10-20');await submit.click();
 await page.locator('dialog [value=no]').click();
 assert.equal(await page.evaluate(()=>changes.length),0);
 await page.evaluate(()=>window.dup=true);
 await submit.click();await page.locator('dialog [value=ok]').click();
 await page.getByText(/Posible duplicado en la fecha/).waitFor();
 await page.evaluate(()=>window.dup=false);
 await submit.click();
 if(process.env.SOFA_SHOTS) await page.locator('dialog').last().screenshot({path:process.env.SOFA_SHOTS+'/fecha.png'});
 await page.locator('dialog [value=ok]').click();
 await input.waitFor({state:'detached'});
 assert.deepEqual(await page.evaluate(()=>changes.map(x=>x.data)),[{service_date:'2026-10-20'}]);
 assert.equal(await page.evaluate(()=>changes[0].filters.service_date),'2026-10-19');
 await page.evaluate(async()=>{line.claim_status='pagada';sub.status='pagada';await show();});
 await openDate.click();await input.fill('2026-10-21');await submit.click();
 const draft=await page.locator('#dateRequest').inputValue();
 assert.match(draft,/REC-QA.*20.10.2026.*21.10.2026/);
 assert.doesNotMatch(draft,/Paciente ficticio|1234567|AUT123/);
 if(process.env.SOFA_SHOTS) await page.locator('dialog').screenshot({path:process.env.SOFA_SHOTS+'/bloqueada.png'});
 await page.locator('[data-cancel]').click();
 assert.equal(await page.evaluate(()=>changes.length),1);
 await page.evaluate(async()=>{line.claim_status='capturada';sub.status='borrador';await show();});
 await openDate.click();await input.fill('2026-10-21');await submit.click();
 await page.evaluate(()=>line.service_date='2026-10-22');
 await page.locator('dialog [value=ok]').click();
 await page.getByText(/La ficha cambió o quedó bloqueada/).waitFor();
 await page.locator('[data-cancel]').click();
 assert.equal(await page.evaluate(()=>changes.length),1);
 await page.evaluate(()=>show('auditor'));assert.equal(await openDate.count(),0);
 // El centro reutiliza las acciones existentes y no envía solicitudes por su cuenta.
 const center=page.locator('#claimCorrections');
 const pick=key=>center.locator('[data-correction="'+key+'"]').click();
 assert.equal(await center.count(),0,'Un auditor no accede al centro de correcciones');
 await page.evaluate(()=>show('admin',{orgId:'org'}));
 assert.equal(await center.count(),0,'Soporte sin edición');
 assert.equal(await page.locator('#authDate').count(),0);
 await page.evaluate(()=>show('admin'));
 await center.locator('summary').press('Enter');
 for(const [key,inputId] of [['date','#serviceDateCorrection'],['authorization','#ca-number'],['authorization-date','#ad_d'],['service','#f_quantity'],['member','#f_patient_name']]){
  await pick(key);
  await page.locator(inputId).waitFor();
  await page.locator('dialog [data-cancel]').click();
  await page.locator('dialog').waitFor({state:'detached'});
 }
 const writes=()=>page.evaluate(()=>[editCalls.length,changes.length]);
 const baseline=await writes();
 await page.evaluate(async()=>{
  line.claim_status='pagada';sub.status='pagada';line.patient_doc='00123456789';
  Object.defineProperty(navigator,'clipboard',{value:{writeText:async text=>{window.clipboardCopy=text;}}});
  await show('capturer');
 });
 await page.setViewportSize({width:390,height:844});
 await center.locator('summary').click();
 const request=center.locator('#correctionDraft');
 for(const field of ['authorization','authorization-date','service','provider','center','member']){
  await pick(field);
  const message=await request.inputValue();
  assert.match(message,/REC-QA/);
  assert.doesNotMatch(message,/Paciente ficticio|1234567|AUT123|00123456789|Notas originales|850|Médico ficticio|ARS ficticia/);
  assert.equal(await page.locator('dialog').count(),0);
 }
 assert.equal(await page.evaluate(()=>window.clipboardCopy),undefined);
 await center.locator('#copyCorrection').click();
 assert.equal(await page.evaluate(()=>window.clipboardCopy),await request.inputValue());
 assert.deepEqual(await writes(),baseline);
 await page.evaluate(async()=>{line.claim_status='capturada';sub.status='borrador';await show();});
 await center.locator('summary').click();
 await pick('provider');
 if(process.env.SOFA_CENTER_SHOT){
  await page.waitForFunction(()=>!document.querySelector('.toast'),null,{timeout:9000});
  await center.screenshot({path:process.env.SOFA_CENTER_SHOT});
 }
 for(const width of [320,390,768,1280]){
  await page.setViewportSize({width,height:844});
  assert.ok(await center.evaluate(el=>el.scrollWidth<=el.clientWidth),'Centro sin desbordamiento '+width);
 }
 await page.evaluate(()=>line.claim_status='pagada');
 await pick('service');
 await page.getByText(/La reclamación cambió o ya no está disponible/).waitFor();
 assert.equal(await page.locator('dialog').count(),0);
 assert.deepEqual(await writes(),baseline);
 assert.deepEqual(errors,[]);console.log('PASS: edición desde ficha con formulario existente, cancelación, validación, error sin pérdida, actualización, bloqueo por estado/rol y secretaria que edita sin borrar');
}finally{await browser.close();}
