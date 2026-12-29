"""Makes an uploaded build available to the external TestFlight group.

Run by the ios-testflight workflow (manual run with only_testers=true), with
the App Store Connect key from the repository secrets. For the build number
given, it:
  1. answers export compliance: the app uses only the encryption built into
     the operating system (HTTPS/TLS), so usesNonExemptEncryption = false;
  2. adds the build to the external group;
  3. adds each tester e-mail given to that group, if not already in it;
  4. submits the build for TestFlight (beta) review, unless already approved
     or waiting.
It prints only ids and states, never the key.
"""
import json
import os
import sys
import time
import urllib.error
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com"
APP_ID = os.environ["ASC_APP_ID"]
BUILD_NUMBER = os.environ["BUILD_NUMBER"]
GROUP_NAME = os.environ["BETA_GROUP"]
TESTERS = [e.strip() for e in os.environ.get("TESTER_EMAILS", "").split(",") if e.strip()]


def token():
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 1000,
         "aud": "appstoreconnect-v1"},
        open(os.environ["ASC_KEY_PATH"]).read(),
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def call(method, path, body=None, ok_conflict=False):
    req = urllib.request.Request(
        API + path, method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={"Authorization": "Bearer " + token(),
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        detail = e.read().decode(errors="replace")
        if ok_conflict and e.code == 409:
            print(f"  ({method} {path}: already done or not allowed now: {detail[:300]})")
            return None
        sys.exit(f"{method} {path} -> {e.code}: {detail[:800]}")


every = call("GET", f"/v1/builds?filter[app]={APP_ID}&limit=50&sort=-uploadedDate"
                    "&fields[builds]=version,processingState,usesNonExemptEncryption,expired")["data"]
for b in every:
    a = b["attributes"]
    print(f"on App Store Connect: build {a['version']} {a['processingState']}"
          f" expired={a.get('expired')} encryption={a.get('usesNonExemptEncryption')}")
    if a["processingState"] == "VALID" and not a.get("expired") \
            and a.get("usesNonExemptEncryption") is None:
        call("PATCH", f"/v1/builds/{b['id']}", {"data": {
            "type": "builds", "id": b["id"],
            "attributes": {"usesNonExemptEncryption": False}}})
        print(f"  export compliance answered for build {a['version']}")

builds = call("GET", f"/v1/builds?filter[app]={APP_ID}&filter[version]={BUILD_NUMBER}"
                     "&fields[builds]=version,processingState,usesNonExemptEncryption")["data"]
if not builds:
    sys.exit(f"build {BUILD_NUMBER} not found")
build = builds[0]
bid, attrs = build["id"], build["attributes"]
print(f"build {BUILD_NUMBER}: {attrs['processingState']}, "
      f"usesNonExemptEncryption={attrs.get('usesNonExemptEncryption')}")
if attrs["processingState"] != "VALID":
    sys.exit("build not processed yet")

if attrs.get("usesNonExemptEncryption") is None:
    call("PATCH", f"/v1/builds/{bid}", {"data": {
        "type": "builds", "id": bid,
        "attributes": {"usesNonExemptEncryption": False}}})
    print("export compliance answered: no non-exempt encryption")

groups = call("GET", f"/v1/apps/{APP_ID}/betaGroups?limit=50")["data"]
group = next((g for g in groups if g["attributes"]["name"] == GROUP_NAME), None)
if group is None:
    sys.exit(f"group {GROUP_NAME!r} not found; groups: "
             + ", ".join(g["attributes"]["name"] for g in groups))
gid = group["id"]
call("POST", f"/v1/betaGroups/{gid}/relationships/builds",
     {"data": [{"type": "builds", "id": bid}]}, ok_conflict=True)
print(f"build {BUILD_NUMBER} in group {GROUP_NAME}")

members = call("GET", f"/v1/betaGroups/{gid}/betaTesters?limit=200&fields[betaTesters]=email")["data"]
emails = {m["attributes"]["email"].lower() for m in members}
for email in TESTERS:
    if email.lower() in emails:
        print("tester already in group")
        continue
    found = call("GET", f"/v1/betaTesters?filter[email]={email}")["data"]
    if found:
        call("POST", f"/v1/betaGroups/{gid}/relationships/betaTesters",
             {"data": [{"type": "betaTesters", "id": found[0]['id']}]}, ok_conflict=True)
    else:
        call("POST", "/v1/betaTesters", {"data": {
            "type": "betaTesters",
            "attributes": {"email": email},
            "relationships": {"betaGroups": {"data": [{"type": "betaGroups", "id": gid}]}}}},
            ok_conflict=True)
    print("tester added to group")

detail = call("GET", f"/v1/builds/{bid}/buildBetaDetail")["data"]["attributes"]
print(f"external state: {detail.get('externalBuildState')}")
if detail.get("externalBuildState") in ("READY_FOR_BETA_SUBMISSION", "MISSING_EXPORT_COMPLIANCE"):
    call("POST", "/v1/betaAppReviewSubmissions", {"data": {
        "type": "betaAppReviewSubmissions",
        "relationships": {"build": {"data": {"type": "builds", "id": bid}}}}},
        ok_conflict=True)
    detail = call("GET", f"/v1/builds/{bid}/buildBetaDetail")["data"]["attributes"]
    print(f"external state now: {detail.get('externalBuildState')}")
