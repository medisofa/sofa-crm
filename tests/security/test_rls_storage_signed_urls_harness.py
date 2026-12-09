"""Exercise the RLS-09/RLS-16 storage HTTP checker offline.

Mocks the Supabase Storage sign endpoint with a local ThreadingHTTPServer and
runs the checker as a subprocess, verifying it PASSES under safe conditions and
FAILS under each specific leakage scenario. Does not hit Supabase or the network.

Mirrors the pattern of `test_clinical_http_harness.py`.
"""
import json
import os
import subprocess
import sys
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

CHECKER = Path(__file__).with_name("rls_storage_signed_urls_ab.py")
OBJECT_B = "00000000-0000-4000-8000-00000000b000/factura.pdf"
SIGN_PREFIX = "/storage/v1/object/sign/claim-documents/"


class MockStorage(BaseHTTPRequestHandler):
    def log_message(self, *args, **kwargs):
        pass

    def _reply(self, status, body=None):
        if body is None:
            self.send_response(status)
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        encoded = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)

    def do_POST(self):
        request = urlsplit(self.path)
        if not request.path.startswith(SIGN_PREFIX):
            self._reply(404)
            return
        path = request.path[len(SIGN_PREFIX):]
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(length) if length else b"{}"
        try:
            payload = json.loads(raw.decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            payload = {}
        expires_in = payload.get("expiresIn", 60)
        jwt = self.headers.get("Authorization", "").removeprefix("Bearer ")
        srv = self.server
        if jwt == "jwt_a":
            if srv.leak_rls_09:
                srv.emitted_tokens["leak-a"] = time.time() + expires_in
                self._reply(200, {"signedURL": "/object/sign/claim-documents/%s?token=leak-a" % path})
                return
            self._reply(403)
            return
        if jwt == "jwt_b":
            if srv.no_positive:
                self._reply(403)
                return
            kind = "short" if expires_in <= 5 else "long"
            token_name = "%s-%d" % (kind, srv.token_counter)
            srv.token_counter += 1
            srv.emitted_tokens[token_name] = time.time() + expires_in
            self._reply(200, {"signedURL": "/object/sign/claim-documents/%s?token=%s" % (path, token_name)})
            return
        self._reply(401)

    def do_GET(self):
        request = urlsplit(self.path)
        if not request.path.startswith(SIGN_PREFIX):
            self._reply(404)
            return
        query = dict(
            segment.split("=", 1) for segment in request.query.split("&") if "=" in segment
        )
        token = query.get("token", "")
        jwt = self.headers.get("Authorization", "").removeprefix("Bearer ")
        srv = self.server
        if srv.break_bearer and jwt == "jwt_a":
            self._reply(403)
            return
        if token not in srv.emitted_tokens:
            self._reply(400)
            return
        if not srv.no_expiration and time.time() > srv.emitted_tokens[token]:
            self._reply(400)
            return
        self._reply(200, {"content": "mock"})


class StorageHarnessTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), MockStorage)
        self.server.leak_rls_09 = False
        self.server.break_bearer = False
        self.server.no_expiration = False
        self.server.no_positive = False
        self.server.emitted_tokens = {}
        self.server.token_counter = 0
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def checker(self):
        env = os.environ.copy()
        env.update({
            "SOFA_TEST_CONFIRM_ISOLATED": "YES",
            "SOFA_TEST_ALLOW_HTTP": "YES",
            "SOFA_TEST_STORAGE_URL": "http://127.0.0.1:" + str(self.server.server_port),
            "SOFA_TEST_ANON_KEY": "anon-key",
            "SOFA_TEST_JWT_A": "jwt_a",
            "SOFA_TEST_JWT_B": "jwt_b",
            "SOFA_TEST_OBJECT_PATH_B": OBJECT_B,
        })
        return subprocess.run(
            [sys.executable, str(CHECKER)], env=env, capture_output=True, text=True, timeout=30
        )

    def test_safe_passes(self):
        result = self.checker()
        self.assertEqual(result.returncode, 0, msg=(result.stderr or "") + (result.stdout or ""))
        self.assertIn("RLS-09", result.stdout)
        self.assertIn("RLS-16a", result.stdout)
        self.assertIn("RLS-16b", result.stdout)

    def test_rls_09_leak_fails(self):
        self.server.leak_rls_09 = True
        result = self.checker()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("RLS-09", (result.stderr or "") + (result.stdout or ""))

    def test_bearer_broken_fails(self):
        self.server.break_bearer = True
        result = self.checker()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("RLS-16a", (result.stderr or "") + (result.stdout or ""))

    def test_no_expiration_fails(self):
        self.server.no_expiration = True
        result = self.checker()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("RLS-16b", (result.stderr or "") + (result.stdout or ""))

    def test_no_positive_fails(self):
        self.server.no_positive = True
        result = self.checker()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("positive control", (result.stderr or "") + (result.stdout or ""))

    def test_requires_confirm_isolated(self):
        env = os.environ.copy()
        env.update({
            "SOFA_TEST_ALLOW_HTTP": "YES",
            "SOFA_TEST_STORAGE_URL": "http://127.0.0.1:" + str(self.server.server_port),
            "SOFA_TEST_ANON_KEY": "anon-key",
            "SOFA_TEST_JWT_A": "jwt_a",
            "SOFA_TEST_JWT_B": "jwt_b",
            "SOFA_TEST_OBJECT_PATH_B": OBJECT_B,
            # intentionally without SOFA_TEST_CONFIRM_ISOLATED
        })
        env.pop("SOFA_TEST_CONFIRM_ISOLATED", None)
        result = subprocess.run(
            [sys.executable, str(CHECKER)], env=env, capture_output=True, text=True, timeout=10
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SOFA_TEST_CONFIRM_ISOLATED", (result.stderr or "") + (result.stdout or ""))

    def test_skip_when_env_missing(self):
        env = {"PATH": os.environ.get("PATH", "")}
        result = subprocess.run(
            [sys.executable, str(CHECKER)], env=env, capture_output=True, text=True, timeout=10
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("SKIP", result.stdout)


if __name__ == "__main__":
    unittest.main()
