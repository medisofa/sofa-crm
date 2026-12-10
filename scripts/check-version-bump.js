#!/usr/bin/env node
/**
 * SOFA · version-bump guard
 *
 * Verifica que los tres sitios de versión del frontend estén alineados y que
 * un PR que toque archivos client (`js/**`, `css/**`, `index.html`, `sw.js`)
 * también bumpee la versión. El bug recurrente que esto previene lo documenta
 * CLAUDE.md §4: PRs #224, #225 y #226 fusionaron cambios de frontend sin
 * bump de versión y Fastly siguió sirviendo la copia cacheada, con el
 * Service Worker sin re-instalar (byte-idéntico), así que los usuarios vieron
 * el código viejo aunque el deploy había corrido.
 *
 * El workflow decide invocarlo sólo en PRs que tocan client-code (via
 * `paths:` del workflow); este script, además, verifica:
 *   1) que los tres sitios (`APP_VERSION`, `sw.js VERSION`, `index.html ?v=`)
 *      tengan el mismo número;
 *   2) que cuando hay cambios client vs la rama base, el número subió.
 *
 * Variables de entorno esperadas (pobladas por el workflow):
 *   BASE_SHA = github.event.pull_request.base.sha
 *   HEAD_SHA = github.event.pull_request.head.sha
 */

const { execSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');

const ROOT = process.cwd();

function die(msg) {
  console.error(`::error::${msg}`);
  process.exit(1);
}

function warn(msg) {
  console.warn(`::warning::${msg}`);
}

function sh(cmd) {
  return execSync(cmd, { encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'] }).trim();
}

// 1 — Leer versión actual de cada sitio.
function readAppVersion() {
  const src = fs.readFileSync(path.join(ROOT, 'js/version.js'), 'utf8');
  const m = src.match(/APP_VERSION\s*=\s*['"]([0-9]+\.[0-9]+\.[0-9]+)['"]/);
  if (!m) die('js/version.js no contiene APP_VERSION con formato X.Y.Z');
  return m[1];
}

function readSwVersion() {
  const src = fs.readFileSync(path.join(ROOT, 'sw.js'), 'utf8');
  const m = src.match(/const\s+VERSION\s*=\s*['"]sofa-shell-([0-9]+\.[0-9]+\.[0-9]+)['"]/);
  if (!m) die('sw.js no contiene const VERSION = \'sofa-shell-X.Y.Z\'');
  return m[1];
}

function readIndexVersions() {
  const src = fs.readFileSync(path.join(ROOT, 'index.html'), 'utf8');
  const matches = [...src.matchAll(/\?v=([0-9]+\.[0-9]+\.[0-9]+)/g)].map((m) => m[1]);
  if (matches.length === 0) die('index.html no contiene ningún `?v=X.Y.Z` en los <link>/<script>');
  return matches;
}

const appV = readAppVersion();
const swV = readSwVersion();
const idxVs = readIndexVersions();
const idxUnique = [...new Set(idxVs)];

console.log(`[info] js/version.js APP_VERSION  = ${appV}`);
console.log(`[info] sw.js        sofa-shell-   = ${swV}`);
console.log(`[info] index.html   ?v=…           = ${idxVs.length} marker(s): ${idxUnique.join(', ')}`);

// 2 — Los tres sitios deben coincidir.
if (idxUnique.length !== 1) {
  die(
    `index.html tiene ${idxUnique.length} versiones distintas de query param (${idxUnique.join(', ')}). ` +
      `Todas deben bumpearse juntas.`,
  );
}
const idxV = idxUnique[0];

if (appV !== swV || appV !== idxV) {
  die(
    `Las tres versiones no coinciden: ` +
      `js/version.js=${appV}, sw.js=${swV}, index.html=${idxV}. ` +
      `CLAUDE.md §4 exige que las tres se muevan juntas; el Service Worker no se re-instala si sw.js no cambia y Fastly sirve cacheado si index.html no cambia.`,
  );
}
console.log(`[ok] Las tres versiones coinciden: ${appV}`);

// 3 — Comparar con la rama base. Si hay cambios client, exigir bump.
const BASE_SHA = process.env.BASE_SHA;
const HEAD_SHA = process.env.HEAD_SHA;
if (!BASE_SHA || !HEAD_SHA) {
  console.log('[info] No hay BASE_SHA/HEAD_SHA (ejecución fuera de PR); solo valida coherencia de versiones.');
  process.exit(0);
}

// Asegurarse de que ambos commits están disponibles localmente.
try {
  sh(`git cat-file -e ${BASE_SHA}`);
} catch {
  try {
    sh(`git fetch --no-tags --depth=1 origin ${BASE_SHA}`);
  } catch (e) {
    die(`No se pudo traer BASE_SHA=${BASE_SHA} del remoto: ${e.message}`);
  }
}

const changed = sh(`git diff --name-only ${BASE_SHA}...${HEAD_SHA}`).split('\n').filter(Boolean);
const clientTouched = changed.filter((f) =>
  /^(?:js|css)\/.+\.(?:js|css)$|^index\.html$|^sw\.js$|^js\/version\.js$/.test(f),
);

if (clientTouched.length === 0) {
  console.log('[ok] No hay cambios client; el guard no exige bump.');
  process.exit(0);
}

console.log(`[info] Archivos client tocados en este PR (${clientTouched.length}):`);
for (const f of clientTouched) console.log(`       ${f}`);

// 4 — Si hay cambios client, debe haber bump. Leer versión del base y comparar.
const baseAppRaw = sh(`git show ${BASE_SHA}:js/version.js`);
const baseAppM = baseAppRaw.match(/APP_VERSION\s*=\s*['"]([0-9]+\.[0-9]+\.[0-9]+)['"]/);
if (!baseAppM) die(`En la rama base no se pudo leer APP_VERSION de js/version.js`);
const baseAppV = baseAppM[1];

console.log(`[info] APP_VERSION en base = ${baseAppV}`);
console.log(`[info] APP_VERSION en head = ${appV}`);

function toNums(v) {
  return v.split('.').map(Number);
}

function cmp(a, b) {
  const [a1, a2, a3] = toNums(a);
  const [b1, b2, b3] = toNums(b);
  if (a1 !== b1) return a1 - b1;
  if (a2 !== b2) return a2 - b2;
  return a3 - b3;
}

if (cmp(appV, baseAppV) <= 0) {
  die(
    `PR toca ${clientTouched.length} archivo(s) client pero APP_VERSION ` +
      `(${appV}) no es mayor que el de la rama base (${baseAppV}). ` +
      `CLAUDE.md §4 exige bump semver: patch en fixes, minor en features. ` +
      `Recordar bumpear también sw.js y los '?v=' de index.html al mismo número.`,
  );
}

console.log(`[ok] Bump detectado: ${baseAppV} → ${appV}, y los tres sitios coinciden.`);
