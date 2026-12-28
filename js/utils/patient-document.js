// El identificador se conserva como texto, incluidos los ceros iniciales.
export function documentDigits(value) {
  return String(value ?? '').replace(/[\s-]/g, '');
}

export function isForeignDocument(value) {
  return /^\d{14}$/.test(documentDigits(value));
}

export const documentHint = 'Cédula dominicana de 11 dígitos o documento extranjero de 14. Se admiten guiones y espacios.';
export const foreignUnavailable = 'El servidor todavía no admite documentos extranjeros de 14 dígitos. No se guardó el servicio. Conserva el número completo.';
