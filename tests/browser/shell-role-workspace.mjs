// Full app boot with simulated session/services. Every external request is blocked.
import assert from 'node:assert/strict';
import {readFile,mkdir} from 'node:fs/promises';
const {chromium}=await import(process.env.SOFA_PLAYWRIGHT_MODULE||'playwright');
const root=new URL('../../',import.meta.url);
const browser=await chromium.launch({executablePath:process.env.SOFA_CHROMIUM||'/usr/bin/chromium',args:['--no-sandbox']});
try {
 for(const workspaceEnabled of [true, false]) for(const role of ['capturer','client']) for(const [size,viewport] of [['escritorio',{width:1366,height:900}],['movil',{width:390,height:844}]]) {
  const page=await browser.newPage({viewport});const errors=[];page.on('pageerror',e=>errors.push(e.message));
  await page.route('**/*',async route=>{
   const u=new URL(route.request().url());if(u.hostname!=='127.0.0.1')return route.abort();
   if(u.pathname==='/preview.html')return route.fulfill({contentType:'text/html',body:`<!doctype html><html lang="es"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/css/variables.css"><link rel="stylesheet" href="/css/components.css"><link rel="stylesheet" href="/css/app.css"><link rel="stylesheet" href="/css/iter18.css"><div id="app"></div><script>window.fakeRole=${JSON.stringify(role)}</script><script type="module" src="/js/app.js"></script></html>`});
   if(u.pathname==='/js/auth.js')return route.fulfill({contentType:'text/javascript',body:`export async function getSession(){return {user:{id:'synthetic-user',email:'synthetic@example.test'}}} export async function loadContext(){return {full_name:'Persona ficticia',is_active:true,memberships:[{organization_id:'org-fake',organization:'Consultorio ficticio',role:window.fakeRole,role_name:window.fakeRole,kind:'client'}]}} export const pickMembership=c=>c.memberships[0];export const rememberMembership=()=>{};export const signOut=()=>{};export const watchAuth=()=>{};export const startInactivityTimer=()=>{};`});
   if(u.pathname==='/js/supabase.js')return route.fulfill({contentType:'text/javascript',body:`const q=new Proxy({},{get:(_,k)=>k==='then'?(ok,fail)=>Promise.resolve({data:[],error:null}).then(ok,fail):()=>q});export const configProblem=()=>null;export const sb=()=>({from:()=>q,rpc:async(name)=>({data:name==='client_account'?{summary:{balance:0,overdue:0,overdue_count:0,open_cases:0},contracts:[],cases:[]}:name==='collection_calendar'?{totals:window.partial?{}:{balance:8250,late_balance:0},by_ars:[]}:name==='day_summary'?{appointments:{total:0,atendida:0,no_asistio:0,pendiente:0},ars_claims:{count:0,claimed:0},private:{count:0,billed:0,pending:0},collected:{total:0},unregistered:[]}:[],error:null}),auth:{mfa:{getAuthenticatorAssuranceLevel:async()=>({data:{currentLevel:'aal1'}})}}});export const supabase=null;`});
   if(u.pathname==='/js/modules/entrada-mfa.js')return route.fulfill({contentType:'text/javascript',body:'export const pedirCodigo=async()=>false;export const exigirInscripcion=async()=>false;'});
   if(u.pathname==='/js/modules/cambio-clave.js')return route.fulfill({contentType:'text/javascript',body:'export const needsPasswordChange=async()=>false;'});
   if(u.pathname==='/js/services/claims.js')return route.fulfill({contentType:'text/javascript',body:'export const captureProviders=async()=>[{id:"provider-fake",full_name:"Dra. Ejemplo",organization_id:"org-fake"}];export const activeArs=async()=>[];'});
   try{let body=await readFile(new URL(u.pathname.slice(1),root));if(workspaceEnabled && u.pathname==='/js/utils/agenda-navigation.js')body=body.toString().replace('AGENDA_WORKSPACE_ENABLED = false','AGENDA_WORKSPACE_ENABLED = true');return route.fulfill({body,contentType:u.pathname.endsWith('.js')?'text/javascript':u.pathname.endsWith('.css')?'text/css':u.pathname.endsWith('.png')?'image/png':'text/plain'});}catch{return route.fulfill({status:404,body:'Missing'});}
  });
  await page.goto('http://127.0.0.1:8897/preview.html');
  await page.locator('#userBtn').waitFor();
  if (!workspaceEnabled) {
   assert.equal(await page.evaluate(()=>location.hash),role==='capturer'?'#/mi-dashboard':'#/mi-panel');
   await page.evaluate(()=>{location.hash='#/agenda';});
   await page.locator('#ag_d').waitFor();
   assert.equal(await page.locator('nav[aria-label="Vistas de agenda"]').count(),0);
   assert.equal(await page.getByRole('link',{name:'Ver la semana'}).count(),1);
   assert.deepEqual(errors,[]);await page.close();continue;
  }
  if(role==='capturer') {await page.locator('#ag_d').waitFor();assert.equal(await page.evaluate(()=>location.hash),'#/agenda');}
  if(role==='client') {await page.getByText('Las ARS le deben').waitFor();assert.equal(await page.evaluate(()=>location.hash),'#/mi-panel');assert.equal(await page.getByText('No se pudo cargar',{exact:true}).count(),0);}
  if(role==='client'){
   const hero=page.locator('.mp-panel .md-hero');
   assert.match(await hero.innerText(),/8,250.00/);
   assert.match(await hero.innerText(),/Cobros al día/);
   if(process.env.SOFA_SHOTS){
    await mkdir(process.env.SOFA_SHOTS,{recursive:true});
    await page.screenshot({path:`${process.env.SOFA_SHOTS}/panel-${size}.png`,fullPage:true});
   }
   await page.locator('.mp-group summary').nth(1).press('Enter');
   await page.locator('.mp-panel a[href="#/mi-dinero"]').waitFor();
   await page.evaluate(async()=>{
    window.partial=true;
    const {render}=await import('/js/modules/mi-panel.js');
    await render(document.querySelector('.mp-panel').parentElement,{membership:{organization_id:'org-test'}});
   });
   assert.match(await hero.innerText(),/Información de cobros incompleta/);
   assert.doesNotMatch(await hero.innerText(),/Cobros al día/);
   assert.equal(await hero.locator('.md-hero-v').innerText(),'—');
   assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  }
  assert.equal(await page.locator('#nav .nav-group-btn').filter({hasText:'Agenda'}).count(),1);
  if(size==='movil'){await page.locator('#menuBtn').click();await page.waitForFunction(()=>document.querySelector('#sidebar').getBoundingClientRect().left>=-1);}
  if(size==='movil' && role==='client'){
   await page.locator('#navSearch').fill('historia clinica');
   await page.locator('#nav a[href="#/historia-clinica"]').waitFor();
   assert.match(await page.locator('#navResultCount').textContent(),/resultado/);
   await page.locator('#navSearch').fill('');
   await page.locator('#closeSidebar').click();
   assert.equal(await page.evaluate(()=>document.activeElement.id),'menuBtn');
   await page.locator('#menuBtn').click();
   await page.waitForFunction(()=>document.querySelector('#sidebar').getBoundingClientRect().left>=-1);
  }
  assert.ok(await page.locator('#nav a[href="#/agenda"]').count());
  if(role==='capturer')assert.equal(await page.locator('#nav a[href="#/radicaciones"]').count(),0);
  if(role==='client') {if(process.env.SOFA_SHOTS){await mkdir(process.env.SOFA_SHOTS,{recursive:true});await page.screenshot({path:`${process.env.SOFA_SHOTS}/shell-client-panel-${size}.png`,fullPage:true});}await page.locator('#nav a[href="#/agenda"]').click();await page.locator('#ag_d').waitFor();assert.equal(await page.evaluate(()=>location.hash),'#/agenda');}
  assert.equal(await page.getByText('No se pudo cargar',{exact:true}).count(),0);
  if(process.env.SOFA_SHOTS){await mkdir(process.env.SOFA_SHOTS,{recursive:true});await page.screenshot({path:`${process.env.SOFA_SHOTS}/shell-${role}-${size}.png`,fullPage:true});}
  assert.deepEqual(errors,[]);await page.close();
 }
 console.log('PASS: full shell boot and workspace rollback with simulated sessions, both roles and sizes.');
} finally {await browser.close();}
