#!/usr/bin/env python3
"""Synthetic clinical access checks for an isolated local Supabase API only.

Requires a running local API and a provisioned synthetic signed encounter.
All credentials and IDs are read from the environment; response bodies are never
printed. This is not a fixture provisioner and must not target shared data.
"""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
import uuid


def local_api_url(value):
    parsed = urllib.parse.urlsplit(value)
    if (parsed.scheme != "http" or parsed.hostname != "127.0.0.1"
            or not parsed.port or parsed.username or parsed.password
            or parsed.path not in ("", "/") or parsed.query or parsed.fragment):
        raise ValueError("API must be http://127.0.0.1:<port> with no path")
    return value.rstrip("/")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def run():
    if os.environ.get("SOFA_SYNTHETIC_ONLY") != "YES":
        raise ValueError("Set SOFA_SYNTHETIC_ONLY=YES for synthetic fixtures")
    api = local_api_url(os.environ["SOFA_LOCAL_API"])
    appointment = str(uuid.UUID(os.environ["SOFA_SYNTHETIC_APPOINTMENT_ID"]))
    apikey = os.environ["SOFA_LOCAL_ANON_KEY"]
    identities = {name: os.environ["SOFA_SYNTHETIC_" + name.upper() + "_JWT"]
                  for name in ("doctor", "secretary", "other_doctor", "other_org")}
    identities["anonymous"] = apikey
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())

    def query(table, select, token):
        params = urllib.parse.urlencode({"select": select, "id" if table == "appointments" else "appointment_id": "eq." + appointment})
        request = urllib.request.Request(api + "/rest/v1/" + table + "?" + params,
                                         headers={"apikey": apikey, "Authorization": "Bearer " + token})
        try:
            with opener.open(request, timeout=5) as response:
                return response.status, json.load(response)
        except urllib.error.HTTPError as error:
            return error.code, None

    def rows(table, columns, identity):
        status, result = query(table, columns, identities[identity])
        if status == 200 and isinstance(result, list):
            return result
        if status in (401, 403):
            return []
        raise RuntimeError("Unexpected response for " + table + ": HTTP " + str(status))

    def require(condition, message):
        if not condition:
            raise RuntimeError(message)

    # Positive controls prevent an empty or broken fixture from passing.
    require(len(rows("appointments", "id", "secretary")) == 1, "secretary must see assigned appointment")
    for view in ("v_encounter_feed", "v_encounter_family"):
        doctor_rows = rows(view, "appointment_id,clinical_json", "doctor")
        require(len(doctor_rows) == 1 and doctor_rows[0].get("clinical_json") is not None, "doctor positive control failed")
        for identity in ("secretary", "other_doctor", "other_org", "anonymous"):
            require(not rows(view, "appointment_id,clinical_json", identity), "clinical view isolation failed")
    for identity in ("secretary", "other_doctor", "other_org", "anonymous"):
        require(not rows("appointments", "id,clinical_json", identity), "direct clinical column isolation failed")
        require(not rows("appointments", "*", identity), "direct wildcard isolation failed")
    print("Clinical HTTP checks passed for the supplied synthetic fixture.")


if __name__ == "__main__":
    try:
        run()
    except (KeyError, ValueError, RuntimeError, AssertionError, OSError) as error:
        print("Clinical HTTP checks did not pass: " + str(error), file=sys.stderr)
        sys.exit(1)
