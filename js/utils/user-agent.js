/**
 * SOFA · 5.52.0 · Describe el equipo del usuario en un texto corto y legible
 * (p. ej. "iPhone · Safari", "Windows 11 · Chrome", "Mac · Chrome").
 *
 * No pretende ser exhaustivo ni confiable (user agents mienten); sirve para que
 * el usuario reconozca su propio equipo en la lista de "Equipos de confianza"
 * y en el correo de registro. Lo que importa es que sea más amigable que el UA
 * crudo o que "MacIntel · Macintosh; Intel Mac OS X 10_15_7".
 */

/** Deduce la plataforma legible (sistema operativo). */
function platformOf(ua) {
  if (!ua) return '';
  // iOS antes que Mac: iPad y iPhone recientes tienen UA que incluye "Macintosh".
  if (/iPhone/i.test(ua)) return 'iPhone';
  if (/iPad/i.test(ua))  return 'iPad';
  if (/Android/i.test(ua)) {
    const m = ua.match(/Android\s+([\d.]+)/i);
    return m ? `Android ${m[1].split('.')[0]}` : 'Android';
  }
  if (/Windows NT 10\.0/i.test(ua)) return /Win64|WOW64/.test(ua) ? 'Windows 10 u 11' : 'Windows';
  if (/Windows NT 6\.3/i.test(ua)) return 'Windows 8.1';
  if (/Windows NT 6\.2/i.test(ua)) return 'Windows 8';
  if (/Windows NT 6\.1/i.test(ua)) return 'Windows 7';
  if (/Windows/i.test(ua)) return 'Windows';
  if (/Mac OS X|Macintosh/i.test(ua)) return 'Mac';
  if (/CrOS/i.test(ua)) return 'Chromebook';
  if (/Linux/i.test(ua)) return 'Linux';
  return '';
}

/** Deduce el navegador. Orden importa: Edge/Opera/Brave contienen "Chrome" en su UA. */
function browserOf(ua) {
  if (!ua) return 'navegador';
  if (/Edg\//.test(ua)) return 'Edge';
  if (/OPR\/|Opera/.test(ua)) return 'Opera';
  if (/Brave/.test(ua)) return 'Brave';
  if (/Firefox\//.test(ua)) return 'Firefox';
  if (/SamsungBrowser/i.test(ua)) return 'Samsung Internet';
  // En iOS todos los navegadores son WebKit con "Safari" al final; distinguimos CriOS/FxiOS.
  if (/CriOS/i.test(ua)) return 'Chrome';
  if (/FxiOS/i.test(ua)) return 'Firefox';
  if (/Chrome\//.test(ua)) return 'Chrome';
  if (/Safari\//.test(ua)) return 'Safari';
  return 'navegador';
}

/**
 * Describe el equipo en un texto corto. Ejemplos reales:
 *   "iPhone · Safari"
 *   "Windows 10 u 11 · Chrome"
 *   "Mac · Chrome"
 *   "Android 15 · Chrome"
 *   "Linux · Firefox"
 */
export function describeDevice(userAgent) {
  const ua = String(userAgent || '').trim();
  if (!ua) return 'Equipo desconocido';
  const plat = platformOf(ua);
  const br = browserOf(ua);
  if (plat && br) return `${plat} · ${br}`;
  if (plat) return plat;
  return br;
}
