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

 await open({role:'capturer'});
 await page.locator('#c_srv option[value="proc"]').waitFor({state:'attached'});
 await page.locator('#c_pat').fill('Paciente QA');await page.locator('#c_nss').fill('123456789');await page.locator('#c_auth').fill('AUT-1');
 await page.locator('#c_dx').fill('I10');await page.locator('#c_amt').fill('1200');await page.locator('#d_reason').fill('Ajuste autorizado QA');
 const doc=page.locator('#c_doc');
 await doc.fill('001-0000000-9999');await doc.blur();
 await page.waitForFunction(()=>calls.some(c=>c.name==='global_patient_lookup' && c.args.p_cedula==='00100000009999'),null,{timeout:5000});
 await page.waitForFunction(()=>calls.some(c=>c.name==='dq_check_claim' && c.args.p_doc==='00100000009999'));
 assert.equal(await page.locator('#c_doc-dq').count(),0);
 await page.locator('#save').click();
 await page.waitForFunction(()=>window.calls.some(c=>c.name==="capture_claim_dx"));
 const a=await page.evaluate(()=>calls.find(c=>c.name==='capture_claim_dx').args);
 assert.equal(a.p_patient_doc,'00100000009999');
 assert.equal(a.p_member,'123456789');
}finally{await browser.close();}
