/** Synthetic banking desk; no external network or real payment data. */
import assert from 'node:assert/strict';
import {readFile,mkdir}from'node:fs/promises';
const{chromium}=await import(process.env.SOFA_PLAYWRIGHT_MODULE||'playwright');
const root=new URL('../../',import.meta.url);
const browser=await chromium.launch({executablePath:process.env.SOFA_CHROMIUM||'/usr/bin/chromium',args:['--no-sandbox']});
try{
 const page=await browser.newPage({viewport:{width:390,height:844},locale:'es-DO'});const errors=[];page.on('pageerror',e=>errors.push(e.message));page.on('dialog',()=>{throw Error('Native prompt must not be used');});
 await page.route('**/*',async route=>{
  const u=new URL(route.request().url());if(u.hostname!=='127.0.0.1')return route.abort();const path=u.pathname;
  if(path==='/')return route.fulfill({contentType:'text/html',body:'<!doctype html><html lang="es"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><link rel="stylesheet" href="/css/reconciliation-workspace.css"><main class="page"></main></html>'});
  if(path==='/js/supabase.js')return route.fulfill({contentType:'text/javascript',body:'export const sb=()=>({rpc:async(name,args)=>{try{return {data:await window.mockRpc(name,args)}}catch(e){return {error:{message:e.message}}}}});'});
  if(path==='/js/utils/diag-log.js')return route.fulfill({contentType:'text/javascript',body:'export const logDiag=()=>{};'});
  if(path==='/js/services/reconciliation-workspace.js')return route.fulfill({contentType:'text/javascript',body:`export async function bankWorkspaceClaims(args){window.workspaceReads.push(args);if(window.claimFailure)throw Error('No se pudo leer aplicaciones');return [{line_id:'line-a',folio:'REC-EJEMPLO-001',submission_id:'sub-a',submission_folio:'RAD-EJEMPLO-001',authorization_number:'00123456789',service_name:'Consulta de ejemplo',claimed:750,applied:500,balance:250}];}`});
  try{return route.fulfill({body:await readFile(new URL(path.slice(1),root)),contentType:path.endsWith('.css')?'text/css':path.endsWith('.js')?'text/javascript':'text/plain'});}catch{return route.fulfill({status:404,body:'Missing'});}
 });
 await page.goto('http://127.0.0.1:8897/');
 await page.evaluate(async()=>{
  window.calls=[];window.workspaceReads=[];window.writes=[];window.failMatch=false;
  window.movements=[
   {id:'dep-a',date:'2026-12-28',description:'Depósito de ejemplo A',reference:'DEMO-028',amount:7012.50,ars:'ARS Demo',ars_guess:'ars-a',status:'sin_conciliar',candidates:[{payment_id:'pay-a',folio:'PAG-018',ars:'ARS Demo',paid_on:'2026-12-28',amount:7012.50,reference:'DEMO-028'}]},
   {id:'dep-b',date:'2026-11-08',description:'Depósito de ejemplo B',reference:'REF-EJEMPLO-002',amount:6912.50,ars:'ARS Demo',ars_guess:'ars-a',status:'sin_conciliar',candidates:[{payment_id:'pay-b',folio:'PAG-EJEMPLO-002',ars:'ARS Demo',paid_on:'2026-12-28',amount:7012.50}]},
   {id:'dep-c',date:'2026-11-07',description:'Depósito conciliado ejemplo',reference:'REF-EJEMPLO-003',amount:750,ars:'ARS Demo',status:'conciliado',payment:{id:'pay-c',folio:'PAG-EJEMPLO-003',ars:'ARS Demo',paid_on:'2026-11-07',amount:750},difference:0}
  ];
  window.mockRpc=async(name,args)=>{
   calls.push({name,args});
   if(name==='bank_overview')return [{organization_id:'org-a',client:'Consultorio de ejemplo',pending:2},{organization_id:'org-b',client:'Otro consultorio de ejemplo',pending:0}];
   if(name==='bank_reconciliation')return {summary:{deposits:3,deposits_amount:14675,matched:1,matched_amount:750,pending:2,pending_amount:13925,differences:0},movements:structuredClone(movements),payments_without_deposit:[],partial:[{id:'sub-a',folio:'RAD-EJEMPLO-001',ars:'ARS Demo',submitted_on:'2026-10-01',claimed:1500,paid:500,glosa_accepted:0,balance:1000,pct:33.33}],unpaid_overdue:[],statements:[],payment_term_days:30};
   if(name==='ars_catalog')return [{id:'ars-a',name:'ARS Demo'}];
   if(name==='bank_open_submissions')return [{id:'sub-a',folio:'RAD-EJEMPLO-001',submitted_on:'2026-10-01',provider:'Médico de ejemplo',balance:window.invalidBalance?null:8000}];
   if(name==='bank_import'){if(args.p_commit)writes.push({name,args});return {errors:[],deposits:1,withdrawals_skipped:0,duplicates:0,rows:[{date:'2026-11-10',description:'Depósito CSV ficticio',reference:'REF-CSV',amount:750,ars:'ARS Demo'}],auto_matched:0};}
   if(name==='bank_match'){if(failMatch)throw Error('No se pudo asociar');const m=movements.find(x=>x.id===args.p_movement),p=m.candidates.find(x=>x.payment_id===args.p_payment);writes.push({name,args});m.status='conciliado';m.payment={...p,id:p.payment_id};m.difference=m.amount-p.amount;m.note=args.p_note;return true;}
   if(name==='bank_unmatch'){writes.push({name,args});movements.find(x=>x.id===args.p_movement).status='sin_conciliar';return true;}
   if(name==='bank_ignore'){writes.push({name,args});const m=movements.find(x=>x.id===args.p_movement);m.status='no_ars';m.note=args.p_reason;return true;}
   if(name==='bank_register_payment'){writes.push({name,args});const m=movements.find(x=>x.id===args.p_movement);m.status='conciliado';m.payment={id:'pay-new',folio:'PAG-EJEMPLO-NUEVO',amount:m.amount,paid_on:m.date,ars:'ARS Demo'};return true;}
   throw Error('Unexpected RPC '+name);
  };
  window.mod=await import('/js/modules/conciliacion.js');window.show=async(role='admin',viewAs=null)=>mod.render(document.querySelector('main'),{role,viewAs});await show();
 });
 await page.locator('#bk-payment').selectOption('pay-a');
 await page.locator('.rw-net-result.is-equal').waitFor();
 assert.equal(await page.locator('.rw-net-result b').textContent(),'RD$ 0.00');
 if(process.env.SOFA_SHOTS){await mkdir(process.env.SOFA_SHOTS,{recursive:true});await page.screenshot({path:process.env.SOFA_SHOTS+'/pagos.png'});}
 await page.locator('.rw-net summary').click();
 assert.match(await page.locator('.rw-net dl').innerText(),/DEMO-028/);
 await page.locator('.rw-switch button').last().click();
 await page.locator('#bk-claims a').first().waitFor();
 await page.locator('.rw-switch button').first().click();
 await page.locator('#bk-deposit').selectOption('dep-b');
 assert.equal(await page.locator('#bk-payment').inputValue(),'');
 await page.locator('#bk-payment').selectOption('pay-b');
 await page.locator('.rw-net-result.is-different').waitFor();
 assert.match(await page.locator('.rw-net-result b').textContent(),/-100.00/);
 await page.locator('.rw-filter-button').click();
 assert.ok(await page.locator('#bk-date,#bk-from').first().isVisible());
 for(const width of [320,390,560,768,1400]){await page.setViewportSize({width,height:844});assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth),true,'Overflow '+width)}
 await page.setViewportSize({width:390,height:844});
 await page.evaluate(async()=>{window.movements[0].amount=null;await show('admin',{orgId:'org-a'});});
 await page.locator('#bk-payment').selectOption('pay-a');
 assert.equal(await page.locator('.rw-net-result b').textContent(),'—');
 assert.equal(await page.locator('#bk-confirm-match').count(),0);
 assert.equal(await page.evaluate(()=>writes.length),0);
 // Un usuario con permiso tampoco puede confirmar sin importes utilizables.
 const registration=page.getByRole('button',{name:'Registrar el pago de la ARS',exact:true});
 for(const amount of [null,'', '   ',false,0,-1,'1.229','NaN','0x1','Infinity']){
  for(const target of ['deposit','payment']){
   await page.evaluate(async({target,amount})=>{
    movements[0].amount=target==='deposit'?amount:'7012.50';
    movements[0].candidates[0].amount=target==='payment'?amount:7012.5;
    await show();
   },{target,amount});
   await page.locator('#bk-payment').selectOption('pay-a');
   assert.equal(await page.locator('#bk-confirm-match').isDisabled(),true);
   assert.equal(await page.locator('.rw-net-result b').textContent(),'—');
   assert.doesNotMatch(await page.locator('.rw-review').textContent(),/Mismo monto|NaN|Infinity|Los montos coinciden/);
   if(target==='deposit')assert.equal(await registration.isDisabled(),true);
  }
 }
 await page.evaluate(async()=>{movements[0].amount='7012.50';movements[0].candidates[0].amount=7012.5;window.invalidBalance=true;await show();});
 await page.locator('#bk-payment').selectOption('pay-a');
 assert.equal(await page.locator('#bk-confirm-match').isEnabled(),true);
 await registration.click();
 await page.getByText(/radicaciones sin saldo válido/).waitFor();
 const register=page.getByRole('button',{name:'Registrar y conciliar',exact:true});
 assert.equal(await register.isDisabled(),true);
 await page.evaluate(async()=>{window.invalidBalance=false;await show();});
 await registration.click();
 const input=page.getByLabel('Monto para RAD-EJEMPLO-001');
 await input.fill('7012.501');
 assert.equal(await register.isDisabled(),true);
 await input.fill('7012.50');
 assert.equal(await register.isEnabled(),true);
 assert.equal(await page.evaluate(()=>writes.length),0);
 assert.deepEqual(errors,[]); console.log('PASS móvil conciliación, igualdad, diferencia, falta importe, filtros, navegación y soporte');
}finally{await browser.close()}
