import assert from 'node:assert/strict';
import {readFile} from 'node:fs/promises';
const {chromium}=await import(process.env.SOFA_PLAYWRIGHT_MODULE||'playwright');
const root=new URL('../../',import.meta.url);
const browser=await chromium.launch({executablePath:'/usr/bin/chromium',args:['--no-sandbox']});
try{
 const page=await browser.newPage({viewport:{width:360,height:1100}}),errors=[];page.on('pageerror',e=>errors.push(e.message));
 await page.route('**/*',async route=>{
  const u=new URL(route.request().url());if(u.hostname!=='127.0.0.1')return route.abort();
  if(u.pathname==='/preview.html')return route.fulfill({contentType:'text/html',body:'<!doctype html><html lang="es" data-theme="light"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><link rel="stylesheet" href="/css/claim-preparation.css"><main class="page"></main></html>'});
  const stub = (body) => route.fulfill({contentType:'text/javascript', body});
  if(u.pathname==='/js/services/finance.js') return stub('export const listPayments=async()=>({data:[],count:0}),arsReconciliation=()=>window.fetchRecon(),voidPayment=()=>{};');
  if(u.pathname==='/js/services/submissions.js') return stub('export const listSubmissions=async()=>({data:[{folio:"RAD-1",balance:10}],count:1});');
  if(u.pathname==='/js/services/catalog.js') return stub('export const listArs=async()=>[{id:"a",name:"ARS A"}];');
  if(u.pathname==='/js/modules/opening-history.js') return stub('export const OPENING_ROLES=[],mountOpeningHistoryPicker=()=>{};');
  if(u.pathname==='/js/utils/diag-log.js')return route.fulfill({contentType:'text/javascript',body:'export const logDiag=()=>{};'});
  try{return route.fulfill({body:await readFile(new URL(u.pathname.slice(1),root)),contentType:u.pathname.endsWith('.css')?'text/css':'text/javascript'});}catch{return route.fulfill({status:404,body:'Missing '+u.pathname});}
 });
 await page.goto('http://127.0.0.1:8898/preview.html');
 page.setDefaultTimeout(4000);
 await page.evaluate(async()=>{
   window.row={ars_id:'a',ars:'ARS A',radicado:100,pagado:80,glosa_aceptada:0,saldo:20};
   window.fetchRecon=async()=>[row];
   const {render}=await import('/js/modules/payments.js');
   await render(document.querySelector('main'),{role:'admin'});
 });
 const csv=page.locator('#csv-recon');
 await page.click('[data-t="conciliacion"]');
 await page.locator('#csv-recon:enabled').waitFor();
 await page.evaluate(()=>window.fetchRecon=async()=>[{...row,saldo:null}]);
 await page.selectOption('#ars','a');
 await page.locator('[data-refresh-recon]').waitFor();
 assert.ok(await csv.isDisabled());
 await page.evaluate(()=>window.fetchRecon=()=>new Promise(resolve=>window.finish=()=>resolve([row])));
 await page.click('[data-refresh-recon]');
 await page.click('[data-t="cobrar"]');
 await page.getByText('Sin plazo confirmado').waitFor();
 await page.evaluate(()=>window.finish());
 assert.ok(await csv.isDisabled());
 assert.ok(await page.getByText('Sin plazo confirmado').isVisible());
 assert.deepEqual(errors,[]);
}finally{await browser.close();}
