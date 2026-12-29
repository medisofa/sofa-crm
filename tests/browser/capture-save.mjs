/**
 * Captura rápida: guardar de verdad. Usa los servicios reales (claims.js, calidad-dato.js, consultorio.js);
 * solo se simula Supabase. Protege la regresión del 11/11 (#146), cuando la pantalla enviaba nombres que el servicio no leía.
 */
import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {chromium}=await import(process.env.SOFA_PLAYWRIGHT_MODULE||'playwright');
const root=new URL('../../',import.meta.url);
const browser=await chromium.launch({executablePath:'/usr/bin/chromium',args:['--no-sandbox']});
try{
 const page=await browser.newPage(),errors=[];page.on('pageerror',e=>errors.push(e.message));
 const mocks={
  '/js/utils/diag-log.js':'export function logDiag(){}',
  '/js/modules/dossier-card.js':'export const dossierPill=()=>"";',
  '/js/modules/captura-camara.js':'export const initCamara=()=>({hayPendientes:()=>true,limpiar(){window.log.push("limpiar")},subirPendientes:async(c,o)=>{window.log.push("subir:"+c.id+":"+c.submission_id+":"+o);return {subidas:1,fallas:[]}}});',
  '/js/modules/capture-identifiers.js':'export const captureIdentifiers=()=>async()=>{};',
  '/js/services/dossier.js':'export const requiredDocsPreview=async()=>[];export const dossierStatus=async()=>({});',
  '/js/supabase.js':`
   const data={providers:[{id:'prov',full_name:'Médico QA',organization_id:'org'}],ars:[{id:'ars',code:'QA',name:'ARS QA',portal_url:'https://example.invalid/pss'}],
     appointments:{id:'cita1',provider_id:'prov',ars_id:'ars',appointment_date:'2026-11-20',patient_name:'Paciente Cita',member_number:'99887766',authorization_number:'AUT-C',patient_doc:''},v_claims:[]};
   const q=(t)=>{const p=new Proxy({},{get:(_,k)=>k==='then'?(ok)=>ok({data:data[t]??[],error:null}):()=>p});return p;};
   export const sb=()=>({from:q,rpc:async(name,args)=>{window.calls.push({name,args});
     if(name==='contracted_services')return {data:[{procedure_id:'proc',name:'Consulta QA',amount:1000,valid_from:'2026-01-01'}],error:null};
     if(name==='capture_claim_dx')return {data:{id:'linea',submission_id:'lote',folio:'REC-QA',status:'capturada'},error:null};
     if(name==='dq_check_claim')return {data:{issues:args.p_doc==='00100000009998'?[{campo:'cedula',efectivo:'bloquear',mensaje:'11 números'}]:args.p_doc==='00100000008'?[{codigo:'cedula_digito',mensaje:'Revise '+args.p_doc,campo:'cedula',efectivo:window.dqLevel||'advertir'}]:[]},error:null};
     if(name==='patient_lookup')return {data:[],error:null};
     return {data:null,error:null};}});`
 };
 await page.route('**/*',async route=>{const p=new URL(route.request().url()).pathname;
  if(p==='/')return route.fulfill({contentType:'text/html',body:'<!doctype html><html lang="es" data-theme="light"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><main class="page"></main><div id="toasts"></div>'});
  return route.fulfill({contentType:p.endsWith('.css')?'text/css':'text/javascript',body:mocks[p]??await readFile(new URL(p.slice(1),root))});});
 await page.goto('http://127.0.0.1:8882/');
 const open=(ctx)=>page.evaluate(async(ctx)=>{window.calls=[];window.log=[];const m=await import('/js/modules/capture.js');await m.render(document.querySelector('main'),ctx);},ctx);

 // 1. Captura normal: todos los datos llegan al servidor, la foto sube antes de limpiar.
 await open({role:'capturer'});
 await page.locator('#c_srv option[value="proc"]').waitFor({state:'attached'});
 assert.notEqual(await page.locator('#c_date').inputValue(),'');           // la fecha viene prellenada
 assert.equal(await page.locator('#arsPortalBtn').count(),1);              // se conserva el botón del portal
 await page.locator('#c_pat').fill('Paciente QA');await page.locator('#c_nss').fill('123456789');await page.locator('#c_auth').fill('AUT-1');
 await page.locator('#c_dx').fill('I10');await page.locator('#c_amt').fill('1200');await page.locator('#d_reason').fill('Ajuste autorizado QA');
 assert.deepEqual(await page.locator('#c_mode option').allTextContents(),['Consulta','Hospitalización','Emergencia','Procedimiento']);
 await page.locator('#c_mode').selectOption('procedimiento');
 const doc=page.locator('#c_doc');
 await doc.fill('001-0000000-9999');await doc.blur();
 await page.waitForFunction(()=>calls.some(c=>c.name==='dq_check_claim' && c.args.p_doc==='00100000009999'));
 assert.equal(await page.locator('#c_doc-dq').count(),0);
 await doc.fill('001-0000000-9998');await doc.blur();
 await page.locator('#c_doc-dq').getByText(/14 dígitos sin recortarlos/).waitFor();
 assert.equal(await doc.inputValue(),'001-0000000-9998');
 await doc.fill('00100000008');await doc.blur();
 await page.locator('#c_doc-dq').waitFor();
 assert.doesNotMatch(await page.locator('#c_doc-dq').innerText(),/00100000008/);
 if(process.env.SOFA_SHOTS) await doc.locator('..').screenshot({path:process.env.SOFA_SHOTS+'/cedula.png'});
 await page.locator('#reviewDoc').click();
 assert.equal(await doc.evaluate(d=>d.selectionEnd-d.selectionStart),11);
 await page.locator('#save').click();
 await page.getByRole('button',{name:'Cancelar'}).click();
 assert.equal(await page.evaluate(()=>calls.some(c=>c.name==='capture_claim_dx')),false);
 await page.evaluate(()=>window.dqLevel='bloquear');
 await doc.dispatchEvent('change');
 await page.locator('#c_doc[data-dq=bloquea]').waitFor();
 await page.locator('#save').click();
 assert.equal(await page.evaluate(()=>calls.some(c=>c.name==='capture_claim_dx')),false);
 await doc.fill('001-0000000-9');await doc.blur();
 assert.equal(await page.locator('#c_doc-dq').count(),0);
 assert.equal(await page.locator('#reviewDoc').isVisible(),false);
 await page.locator('#save').click();
 await page.waitForFunction(()=>window.log.includes('limpiar'));
 const a=await page.evaluate(()=>calls.find(c=>c.name==='capture_claim_dx').args);
 assert.equal(a.p_care_mode,'procedimiento');
 assert.deepEqual([a.p_provider,a.p_ars,a.p_procedure,a.p_patient_name,a.p_member,a.p_authorization,a.p_diagnosis,a.p_amount,a.p_discrepancy_reason,a.p_quantity,a.p_allow_duplicate],
   ['prov','ars','proc','Paciente QA','123456789','AUT-1','I10',1200,'Ajuste autorizado QA',1,false]);
 assert.ok(a.p_service_date);
 assert.deepEqual(await page.evaluate(()=>log.slice(0,2)),['subir:linea:lote:org','limpiar']);

 // 2. Desde la agenda: se prellena con la cita y al guardar la cita queda vinculada.
 await open({role:'capturer',arg:'cita-cita1'});
 await page.locator('#c_srv option[value="proc"]').waitFor({state:'attached'});
 assert.equal(await page.locator('#c_pat').inputValue(),'Paciente Cita');
 assert.equal(await page.locator('#c_nss').inputValue(),'99887766');
 await page.locator('#c_srv').selectOption('proc');
 await page.locator('#save').click();
 await page.waitForFunction(()=>location.hash==='#/hoy');
 assert.deepEqual(await page.evaluate(()=>calls.find(c=>c.name==='link_appointment_claim').args),{p_appointment:'cita1',p_line:'linea'});
 // 3. En móvil, cancelar mantiene la captura y no registra la reclamación.
 await page.setViewportSize({width:390,height:844});
 await open({role:'capturer'});
 await page.locator('#c_srv option[value="proc"]').waitFor({state:'attached'});
 assert.equal(await page.locator('#c_prov').isVisible(),false);
 await page.locator('[aria-controls="c_patient"]').click();
 await page.locator('#save').click();
 assert.equal(await page.locator('#c_pat').isVisible(),true);
 assert.equal(await page.locator('#c_pat').evaluate(el=>document.activeElement===el),true);
 await page.locator('#c_pat').fill('Paciente de prueba');
 await page.locator('#c_nss').fill('123456789');
 await page.locator('#c_auth').fill('AUT-5628');
 await page.locator('[aria-controls="c_patient"]').click();
 assert.equal(await page.locator('#c_nss').isVisible(),false);
 await page.locator('#c_plus').click();
 assert.match(await page.locator('#c_total').textContent(),/2,000/);
 for(const width of [320,390]){
  await page.setViewportSize({width,height:844});
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),'Sin desborde en captura '+width);
 }
 if(process.env.SOFA_SHOTS){
  await page.waitForFunction(()=>!document.querySelector('.toast'));
  await page.screenshot({path:process.env.SOFA_SHOTS+'/captura.png',fullPage:true});
 }
 await page.locator('#save').click();
 if(process.env.SOFA_SHOTS) await page.screenshot({path:process.env.SOFA_SHOTS+'/revisar.png'});
 assert.match(await page.locator('dialog').textContent(),/2,000/);
 assert.doesNotMatch(await page.locator('dialog').textContent(),/123456789/);
 await page.getByRole('button',{name:'Cancelar'}).click();
 assert.equal(await page.evaluate(()=>calls.filter(c=>c.name==='capture_claim_dx').length),0);
 assert.equal(await page.locator('#c_qty').inputValue(),'2');
 await page.locator('#c_minus').click();
 await page.locator('#c_amt').fill('1290.50');
 await page.locator('#d_reason').fill('Ajuste de prueba');
 assert.match(await page.locator('#c_total').textContent(),/1,290.50/);
 await page.locator('#save').click();
 await page.getByRole('button',{name:'Guardar reclamación'}).click();
 await page.waitForFunction(()=>window.log.includes('limpiar'));
 assert.deepEqual(await page.evaluate(()=>calls.filter(c=>c.name==='capture_claim_dx').map(c=>c.args.p_amount)),[1290.50]);
 assert.equal(await page.locator('#c_pat').isVisible(),true);
 assert.deepEqual(errors,[]);
 console.log('PASS: captura guarda todos los datos, sube la foto, conserva el portal ARS y cierra la cita de la agenda');
}finally{await browser.close();}
