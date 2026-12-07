import { canSee, findRoute } from './permissions.js';

// Solo accesos a funciones existentes. Nunca se agregan permisos ni consultas globales.
const sections = [
  { title: 'Consultorios y acompañamiento', description: 'Ayudar al médico y a la secretaria a completar su puesta en marcha y resolver obstáculos.', routes: ['clientes', 'puesta-en-marcha', 'salud-clientes', 'casos-servicio'] },
  { title: 'Tareas y avisos internos', description: 'Revisar responsables, fechas y pendientes. Los avisos actuales se configuran en sus pantallas; este centro no envía notificaciones.', routes: ['tareas', 'mi-bandeja', 'hoy', 'mis-avisos', 'cola-correos'] },
  { title: 'Seguimiento de facturación del consultorio', description: 'Accesos a las etapas existentes. Seleccione el consultorio autorizado dentro de cada pantalla; estos importes no son ingresos de SoFa.', routes: ['reclamaciones', 'preradicacion', 'radicaciones', 'glosas', 'pagos', 'conciliacion', 'cartera'] },
  { title: 'Uso, rendimiento y guías', description: 'Consultar tiempos de carga y formación disponible. Las mediciones de carga no evalúan productividad ni demuestran malas prácticas.', routes: ['rendimiento', 'autoentrenamiento', 'guias'] },
  { title: 'Resultados y finanzas de SoFa', description: 'Consultar los indicadores de dirección, honorarios y suscripciones de la empresa.', routes: ['direccion', 'honorarios', 'planes', 'suscripciones'] }
];

export function managementCatalog(role) {
  if (!['admin', 'super_admin'].includes(role)) return [];
  return sections.map(({ routes, ...section }) => ({ ...section,
    links: routes.filter((route) => canSee(route, role) && findRoute(route)?.ready)
      .map((route) => ({ route, label: findRoute(route).label }))
  })).filter((section) => section.links.length);
}
