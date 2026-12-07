"""Exercise the HTTP checker offline; this does not test PostgreSQL or JWTs."""
import json
import os
from pathlib import Path
import subprocess
import sys
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

CHECKER = Path(__file__).with_name("clinical_http_isolation.py")
SYNTHETIC_ID = "00000000-0000-4000-8000-000000000001"


class SyntheticAPI(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        request = urlsplit(self.path)
        table = request.path.rsplit("/", 1)[-1]
        columns = parse_qs(request.query).get("select", [""])[0]
        role = self.headers.get("Authorization", "").removeprefix("Bearer ")
        clinical = table != "appointments" or columns != "id"
        if not clinical:
            rows = [{"id": SYNTHETIC_ID}] if role == "secretary" and not self.server.no_positive else []
        elif role == "doctor" and table != "appointments":
            rows = [{"appointment_id": SYNTHETIC_ID, "clinical_json": {"synthetic": True}}]
        elif role == "secretary" and self.server.leak:
            rows = [{"appointment_id": SYNTHETIC_ID, "clinical_json": {"synthetic": True}}]
        else:
            rows = []
        encoded = json.dumps(rows).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(encoded)))
        self.end_headers()
        self.wfile.write(encoded)


class ClinicalHTTPHarnessTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), SyntheticAPI)
        self.server.leak = False
        self.server.no_positive = False
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()

    def checker(self):
        env = os.environ.copy()
        env.update({"SOFA_SYNTHETIC_ONLY": "YES", "SOFA_LOCAL_API": "http://127.0.0.1:" + str(self.server.server_port),
                    "SOFA_SYNTHETIC_APPOINTMENT_ID": SYNTHETIC_ID, "SOFA_LOCAL_ANON_KEY": "anonymous",
                    "SOFA_SYNTHETIC_DOCTOR_JWT": "doctor", "SOFA_SYNTHETIC_SECRETARY_JWT": "secretary",
                    "SOFA_SYNTHETIC_OTHER_DOCTOR_JWT": "other_doctor", "SOFA_SYNTHETIC_OTHER_ORG_JWT": "other_org"})
        return subprocess.run([sys.executable, str(CHECKER)], env=env, capture_output=True, text=True, timeout=10)

    def test_safe_model_passes(self):
        self.assertEqual(self.checker().returncode, 0)

    def test_leak_fails(self):
        self.server.leak = True
        result = self.checker()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("clinical view isolation failed", result.stderr)

    def test_missing_positive_control_fails(self):
        self.server.no_positive = True
        result = self.checker()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("secretary must see assigned appointment", result.stderr)


if __name__ == "__main__":
    unittest.main()
