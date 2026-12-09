#!/usr/bin/env python3
"""SOFA — RLS-09 y RLS-16: aislamiento de signed URLs de Storage.

Read-only HTTP contra un proyecto Supabase NO productivo. Cierra los dos casos
que `tests/security/rls_isolation_ab.sql` deja fuera por requerir HTTP real.

Casos cubiertos:

  RLS-09  médico A pide una nueva signed URL para un objeto de org B en
          `claim-documents`. Debe ser denegado en tiempo de firma (HTTP 400/401/
          403/404) — la RLS de `storage.objects` evalúa INSERT/SELECT antes de
          emitir el token.

  RLS-16a signed URL emitido por médico B para su propio objeto es un bearer:
          cualquiera con el URL lo abre (200) hasta expiración/invalidación.
          Este test VERIFICA esa semántica (no la "falla": es intencional por
          diseño de Supabase Storage).

  RLS-16b signed URL con `expiresIn` corto deja de servir una vez vencido
          (HTTP 400). Si no vence nunca o devuelve 200 con el token vencido, el
          test falla — evidencia de token sin expiración efectiva.

Positive controls:

  * médico B DEBE poder firmar su propio objeto (sin esto, un RLS roto se vería
    como "A denegado, B denegado" y pasaría como seguro).

Variables de entorno (todas requeridas, SKIP si falta alguna):

  SOFA_TEST_STORAGE_URL         base, p. ej. https://xxx.supabase.co
  SOFA_TEST_ANON_KEY            anon key (público, no service_role)
  SOFA_TEST_JWT_A               JWT real de médico A obtenido por login
  SOFA_TEST_JWT_B               JWT real de médico B obtenido por login
  SOFA_TEST_OBJECT_PATH_B       ruta relativa a `claim-documents` de un objeto
                                de org B, p. ej. "{org_b_uuid}/factura.pdf"
  SOFA_TEST_CONFIRM_ISOLATED    "YES" obligatorio como salvaguarda anti-prod

NUNCA correr contra `bpwjhgpzhzhiocoxrvzq`. NUNCA usar `service_role`:
rolbypassrls=true salta RLS y daría falso aprobado.
"""
import os
import sys
import json
import time
import urllib.error
import urllib.parse
import urllib.request


REQUIRED_ENV = (
    "SOFA_TEST_STORAGE_URL",
    "SOFA_TEST_ANON_KEY",
    "SOFA_TEST_JWT_A",
    "SOFA_TEST_JWT_B",
    "SOFA_TEST_OBJECT_PATH_B",
)

BUCKET = "claim-documents"
SHORT_EXPIRY_S = 2
EXPIRY_MARGIN_S = 5
SIGN_EXPIRY_S = 60


def must_env():
    missing = [name for name in REQUIRED_ENV if not os.environ.get(name)]
    if missing:
        print("SKIP: missing staging credentials/configuration: " + ", ".join(missing))
        sys.exit(2)


def must_isolated():
    if os.environ.get("SOFA_TEST_CONFIRM_ISOLATED") != "YES":
        raise SystemExit(
            "FAIL: confirm isolated staging target (SOFA_TEST_CONFIRM_ISOLATED=YES)"
        )


def base_url():
    raw = os.environ["SOFA_TEST_STORAGE_URL"].rstrip("/")
    allow_http = os.environ.get("SOFA_TEST_ALLOW_HTTP") == "YES"
    if not raw.startswith("https://") and not allow_http:
        raise SystemExit("FAIL: HTTPS required (set SOFA_TEST_ALLOW_HTTP=YES for harness)")
    return raw


def sign(path, jwt, expires_in=SIGN_EXPIRY_S):
    """POST signed URL request. Returns (status_code, body_dict_or_None)."""
    base = base_url()
    anon = os.environ["SOFA_TEST_ANON_KEY"]
    url = base + "/storage/v1/object/sign/" + BUCKET + "/" + urllib.parse.quote(path, safe="/")
    body = json.dumps({"expiresIn": expires_in}).encode("utf-8")
    request = urllib.request.Request(
        url,
        data=body,
        method="POST",
        headers={
            "apikey": anon,
            "Authorization": "Bearer " + jwt,
            "Content-Type": "application/json",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return response.status, json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        return error.code, None


def fetch_signed(signed_url_value, extra_header=None):
    """GET signed URL. Returns status only; body is ignored (no logging)."""
    base = base_url()
    if signed_url_value.startswith("http://") or signed_url_value.startswith("https://"):
        url = signed_url_value
    elif signed_url_value.startswith("/storage/v1"):
        url = base + signed_url_value
    elif signed_url_value.startswith("/"):
        url = base + "/storage/v1" + signed_url_value
    else:
        url = base + "/storage/v1/" + signed_url_value
    headers = {"apikey": os.environ["SOFA_TEST_ANON_KEY"]}
    if extra_header:
        headers.update(extra_header)
    request = urllib.request.Request(url, method="GET", headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            return response.status
    except urllib.error.HTTPError as error:
        return error.code


def extract_signed(body):
    """Supabase ha devuelto `signedURL` y, en versiones intermedias, `signedUrl`
    o `url`. Aceptamos las tres formas."""
    if not isinstance(body, dict):
        return None
    return body.get("signedURL") or body.get("signedUrl") or body.get("url")


def positive_control_b_signs_own():
    path_b = os.environ["SOFA_TEST_OBJECT_PATH_B"]
    jwt_b = os.environ["SOFA_TEST_JWT_B"]
    code, body = sign(path_b, jwt_b, expires_in=SIGN_EXPIRY_S)
    if code != 200:
        raise SystemExit(
            "FAIL positive control RLS-09: médico B no pudo firmar su propio objeto (HTTP %d)" % code
        )
    signed = extract_signed(body)
    if not signed:
        raise SystemExit(
            "FAIL positive control RLS-09: respuesta de sign sin signedURL/signedUrl/url"
        )
    return signed


def rls_09_a_cannot_sign_b():
    path_b = os.environ["SOFA_TEST_OBJECT_PATH_B"]
    jwt_a = os.environ["SOFA_TEST_JWT_A"]
    code, _ = sign(path_b, jwt_a, expires_in=SIGN_EXPIRY_S)
    if code in (400, 401, 403, 404):
        return "PASS: RLS-09 médico A denegado al firmar objeto de org B (HTTP %d)" % code
    raise SystemExit(
        "FAIL RLS-09: médico A pudo firmar objeto de org B (HTTP %d) — RLS no bloqueó la firma cross-tenant"
        % code
    )


def rls_16a_bearer_semantics(signed_url):
    code_anon = fetch_signed(signed_url)
    if code_anon != 200:
        raise SystemExit(
            "FAIL RLS-16a: signed URL emitido por B no se pudo descargar sin sesión (HTTP %d)"
            % code_anon
        )
    code_with_a = fetch_signed(
        signed_url, extra_header={"Authorization": "Bearer " + os.environ["SOFA_TEST_JWT_A"]}
    )
    if code_with_a != 200:
        raise SystemExit(
            "FAIL RLS-16a: signed URL fue bloqueado al enviar JWT de A (HTTP %d) — inconsistente con bearer"
            % code_with_a
        )
    return "PASS: RLS-16a signed URL de B funciona como bearer (200 anon y 200 con JWT ajeno)"


def rls_16b_expiration():
    path_b = os.environ["SOFA_TEST_OBJECT_PATH_B"]
    jwt_b = os.environ["SOFA_TEST_JWT_B"]
    code, body = sign(path_b, jwt_b, expires_in=SHORT_EXPIRY_S)
    if code != 200:
        raise SystemExit(
            "FAIL RLS-16b: no se pudo emitir signed URL corto para probar expiración (HTTP %d)" % code
        )
    signed = extract_signed(body)
    if not signed:
        raise SystemExit("FAIL RLS-16b: respuesta de sign sin URL")
    time.sleep(EXPIRY_MARGIN_S)
    code_expired = fetch_signed(signed)
    if code_expired in (400, 401, 403):
        return "PASS: RLS-16b signed URL expirado deja de servir (HTTP %d tras %ds)" % (
            code_expired,
            EXPIRY_MARGIN_S,
        )
    raise SystemExit(
        "FAIL RLS-16b: signed URL expirado seguía sirviendo (HTTP %d) — token sin expiración efectiva"
        % code_expired
    )


def run():
    must_env()
    must_isolated()
    results = []
    signed_url = positive_control_b_signs_own()
    results.append("PASS: positive control — médico B puede firmar su propio objeto")
    results.append(rls_09_a_cannot_sign_b())
    results.append(rls_16a_bearer_semantics(signed_url))
    results.append(rls_16b_expiration())
    print("\n".join(results))


if __name__ == "__main__":
    try:
        run()
    except SystemExit:
        raise
    except (KeyError, ValueError, RuntimeError, OSError, urllib.error.URLError) as error:
        print("Storage HTTP checks did not pass: " + str(error), file=sys.stderr)
        sys.exit(1)
