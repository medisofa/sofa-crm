/**
 * SOFA · Test regresivo: html`` de dom.js escapa interpolaciones de datos.
 *
 * Deriva del hallazgo [FALSA ALARMA §4.4] de Fase E de Etapa 02 (SOFA-UX-2026):
 * delivery-report.js inyecta patient_name, provider.full_name, ars_name y otros
 * valores de la radicación en templates html``. Si html no escapa, cualquiera
 * que capture un intake con "<img src=x onerror=alert(1)>" como nombre del
 * paciente dispararía XSS al imprimir la constancia. Por lectura directa de
 * utils/dom.js esto está prevenido por construcción, pero una prueba empírica
 * atrapa cualquier regresión futura.
 */
import assert from 'node:assert/strict';
import { html, raw, esc } from '../js/utils/dom.js';

// 1 · esc() cubre los 5 metacaracteres del sub-conjunto HTML/attr
assert.equal(esc('<script>alert(1)</script>'), '&lt;script&gt;alert(1)&lt;/script&gt;');
assert.equal(esc('"><img src=x onerror=alert(1)>'), '&quot;&gt;&lt;img src=x onerror=alert(1)&gt;');
assert.equal(esc(`O'Reilly & Sons`), 'O&#39;Reilly &amp; Sons');
assert.equal(esc(null), '');
assert.equal(esc(undefined), '');

// 2 · html`` interpola valores crudos pasándolos por esc
const payload = '<img src=x onerror=alert(1)>';
const t1 = html`<p>${payload}</p>`.toString();
assert.ok(!t1.includes('<img src=x'), 'html`` NO debe dejar pasar HTML crudo en interpolaciones');
assert.ok(t1.includes('&lt;img src=x'), 'html`` debe escapar < en interpolaciones');

// 3 · Simulación del caso real de delivery-report.js: nombre de paciente malicioso
const patient = { name: `"><script>steal()</script>` };
const row = html`<td>${patient.name}</td>`.toString();
assert.ok(!row.includes('<script>'), 'nombre de paciente malicioso NO debe inyectar <script>');
assert.ok(row.includes('&quot;&gt;&lt;script&gt;'), 'comillas y < deben quedar escapadas');

// 4 · raw() permite HTML confiable sin escape — único camino para HTML pre-construido
const safe = html`<div>${raw('<b>bold</b>')}</div>`.toString();
assert.equal(safe, '<div><b>bold</b></div>');

// 5 · Arrays: cada elemento se escapa por separado
const items = ['<a>', '<b>', '<c>'];
const list = html`<ul>${items.map((i) => html`<li>${i}</li>`)}</ul>`.toString();
assert.equal(list, '<ul><li>&lt;a&gt;</li><li>&lt;b&gt;</li><li>&lt;c&gt;</li></ul>');

// 6 · null / undefined / false se omiten
assert.equal(html`<span>${null}${undefined}${false}</span>`.toString(), '<span></span>');

console.log('PASS: html`` de dom.js escapa interpolaciones y respeta raw() y arrays anidados.');
