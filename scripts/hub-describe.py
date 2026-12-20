#!/usr/bin/env python3
"""Push hub/*.md and hub/short-*.txt to the Docker Hub repo descriptions.

  DOCKERHUB_NAMESPACE=mcavage scripts/hub-describe.py <jwt|--login USER SECRET>

CI passes --login USER TOKEN; locally any Hub bearer token works.
"""
import json, os, sys, urllib.request, urllib.error

ns = os.environ["DOCKERHUB_NAMESPACE"]
here = os.path.dirname(os.path.abspath(__file__))
hub = os.path.join(here, "..", "hub")

def call(method, url, body=None, token=None):
    req = urllib.request.Request(url, method=method, data=json.dumps(body).encode() if body else None)
    req.add_header("Content-Type", "application/json")
    if token:
        req.add_header("Authorization", "Bearer " + token)
    try:
        return json.loads(urllib.request.urlopen(req).read() or b"{}")
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {url}: HTTP {e.code} {e.read().decode()[:300]}")

if sys.argv[1] == "--login":
    token = call("POST", "https://hub.docker.com/v2/auth/token",
                 {"identifier": sys.argv[2], "secret": sys.argv[3]})["access_token"]
else:
    token = sys.argv[1]

for repo, doc, short in (("hermes-signal", "kit.md", "short-kit.txt"),
                         ("hermes-signal-workload", "workload.md", "short-workload.txt"),
                         ("hermes-signal-base", "base.md", "short-base.txt"),
                         ("hermes-signal-runtime", "runtime.md", "short-runtime.txt")):
    body = {"description": open(os.path.join(hub, short)).read().strip(),
            "full_description": open(os.path.join(hub, doc)).read()}
    call("PATCH", f"https://hub.docker.com/v2/repositories/{ns}/{repo}/", body, token)
    print(f"updated {ns}/{repo}")
