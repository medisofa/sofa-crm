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
  if(u.pathname==='/js/services/catalog.js')return stub('export const listArs=async()=>[];');
  if(u.pathname==='/js/services/submissions.js')return stub(`
   export const procedureOptions=async()=>({procs:[{id:'qa',description:'Consulta'}],tariffs:[]});
   export const newSubmission=0,activeProviders=0,providerCodes=0,setLineCheck=0;
   export const checkDuplicate=async()=>[],lookupTariff=async()=>null;
   export async function updateLine(id,d){
     if(window.rejectDoc)throw Error('service_lines_patient_doc_check');
     window.saved.push(d);
   }
   export const addLine=updateLine;
   export async function importLines(id,rows){
     if(window.rejectDoc)throw Error('service_lines_patient_doc_check');
     window.imported=rows;
     return {ok:true};
   }`);
  if(u.pathname==='/js/utils/diag-log.js')return route.fulfill({contentType:'text/javascript',body:'export const logDiag=()=>{};'});
  try{return route.fulfill({body:await readFile(new URL(u.pathname.slice(1),root)),contentType:u.pathname.endsWith('.css')?'text/css':'text/javascript'});}catch{return route.fulfill({status:404,body:'Missing '+u.pathname});}
 });
 await page.goto('http://127.0.0.1:8898/preview.html');
 page.setDefaultTimeout(4000);
 await page.evaluate(async()=>{
   const {lineDialog}=await import('/js/modules/submission-dialogs.js');
   window.saved=[];
   window.openService=(edit)=>{
     lineDialog({period:'2025-01-01'},edit?{id:'test',patient_name:'Paciente QA',service_date:'2025-01-02',
       procedure_id:'qa',unit_amount:50,member_number:'123',patient_doc:'00100000009999'}:null);
   };
   openService(true);
 });
 const doc=page.locator('#f_patient_doc'), foreign=page.locator('#foreign-doc');
 const submit=()=>page.locator('form [type=submit]').click();
 await foreign.waitFor();
 assert.ok(await foreign.isChecked());
 for(const invalid of ['00100000009','0010000000999','001000000099999','00100000009999A']){
   await doc.fill(invalid);
   await submit();
   await page.getByText('El documento extranjero requiere 14 dígitos.').waitFor();
 }
 await page.evaluate(()=>window.rejectDoc=true);
 await doc.fill('001-0000000-9999');
 await submit();
 await page.getByText(/El servidor todavía/).waitFor();
 assert.equal(await doc.inputValue(),'001-0000000-9999');
 await page.evaluate(()=>window.rejectDoc=false);
 await submit();
 await doc.waitFor({state:'hidden'});
 for(const value of ['00100000009999','00100000009']){
   await page.evaluate(()=>openService(false));
   await page.fill('#f_patient_name','Paciente QA');
   await page.fill('#f_member_number','123');
   await page.selectOption('#f_procedure_id','qa');
   await page.fill('#f_unit_amount','50');
   await doc.fill(value);
   await submit();
   await doc.waitFor({state:'hidden'});
 }
 assert.deepEqual(await page.evaluate(()=>saved.map(d=>d.patient_doc)),['00100000009999','00100000009999','00100000009']);
 await page.evaluate(async()=>{
   const {importDialog}=await import('/js/modules/submission-dialogs.js');
   importDialog({id:'qa',folio:'QA'});
 });
 const paste=page.locator('#f_paste');
 const csv='Fecha;Afiliado;Documento;NSS;Autorización;Código;Cantidad;Monto\n02/01/2025;QA;001-0000000-9999;0001;QA;A;1;50';
 await paste.fill(csv+'\n02/01/2025;QA;000123456789;0002;QB;A;1;50');
 await submit();
 await page.locator('#doc-review').getByText(/filas: 2/).waitFor();
 assert.equal(await page.evaluate(()=>window.imported),undefined);
 await page.evaluate(()=>window.rejectDoc=true);
 await paste.fill(csv);
 await submit();
 await page.getByText(/comprueba el lote/).waitFor();
 assert.equal(await paste.inputValue(),csv);
 await page.evaluate(()=>window.rejectDoc=false);
 await submit();
 await paste.waitFor({state:'hidden'});
 assert.deepEqual(await page.evaluate(()=>imported.map(r=>[r.cedula,r.nss])),[['00100000009999','0001']]);
 assert.deepEqual(errors,[]);
}finally{await browser.close();}
