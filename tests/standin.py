"""A stand-in for Datacircle's API on 127.0.0.1, for the tests: the four calls with small answers, the API's 400, 404 and 429,
gzip when asked. Each request is a line of the log file (path, query, Accept-Encoding).

python3 tests/standin.py <port> <log file>
"""

import gzip
import json
import sys
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PLAN = {"api": "Employee email", "provider": "GetProspect", "plan": "Growth 50k", "rank": 1, "score": 84.1, "perThousand": 7.98,
        "billing": "monthly", "pay": 399, "currency": "USD", "termMonths": 1,
        "page": "https://datacircle.dev/find-email-apis/getprospect/growth-50k"}
PLANS = [
    PLAN,
    {**PLAN, "provider": "WizLeads", "plan": "Cartel", "rank": 2, "score": 78.2, "perThousand": 4.49, "pay": 449, "termMonths": 3,
     "page": "https://datacircle.dev/find-email-apis/wizleads/cartel"},
    {**PLAN, "provider": "Bright Data", "plan": "Enterprise", "rank": None, "score": None, "perThousand": None, "billing": "contact",
     "pay": None, "termMonths": None, "page": None},
    {**PLAN, "provider": "Hunter", "plan": "Free", "rank": 40, "score": 50.0, "perThousand": 0, "billing": "free", "pay": 0,
     "currency": "EUR", "termMonths": None, "page": "https://datacircle.dev/find-email-apis/hunter/free"},
]
APIS = [
    {"api": "Employee email", "slug": "email-finder", "plans": 5469, "providers": 361,
     "sheetPage": "https://datacircle.dev/email-finder-api-pricing", "bestPage": "https://datacircle.dev/best-email-finder-api",
     "best": {"provider": "GetProspect", "plan": "Growth 50k", "score": 84.1, "perThousand": 7.98}},
    {"api": "Email validation", "slug": "email-verification", "plans": 9618, "providers": 623,
     "sheetPage": "https://datacircle.dev/email-verification-api-pricing",
     "bestPage": "https://datacircle.dev/best-email-verification-api",
     "best": {"provider": "pingutil", "plan": "Free API key", "score": 82.3, "perThousand": 0}},
    {"api": "Company profile", "slug": "linkedin-company-data", "plans": 1200, "providers": 90,
     "sheetPage": "https://datacircle.dev/linkedin-company-data-api-pricing",
     "bestPage": "https://datacircle.dev/best-linkedin-company-data-api", "best": None},
]
SLUGS = [api["slug"] for api in APIS]
SLOW = {"left": 1}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def send(self, status, answer, headers=None):
        body = json.dumps(answer).encode()
        gz = "gzip" in (self.headers.get("Accept-Encoding") or "")
        if gz:
            body = gzip.compress(body)
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        if gz:
            self.send_header("Content-Encoding", "gzip")
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        url = urllib.parse.urlsplit(self.path)
        query = dict(urllib.parse.parse_qsl(url.query))
        with open(sys.argv[2], "a") as log:
            log.write(json.dumps({"path": url.path, "query": query, "gzip": self.headers.get("Accept-Encoding"),
                                  "agent": self.headers.get("User-Agent")}) + "\n")
        path = url.path.removeprefix("/v1")
        if path == "/apis":
            return self.send(200, APIS)
        if path.startswith("/apis/") and path.endswith("/best"):
            slug = urllib.parse.unquote(path[len("/apis/"):-len("/best")])
            if slug not in SLUGS:
                return self.send(404, {"error": f"no API has the slug {slug}", "slugs": SLUGS})
            limit = int(query.get("limit", 10))
            api = next(a for a in APIS if a["slug"] == slug)
            return self.send(200, {"api": api["api"], "slug": slug, "sheetPage": api["sheetPage"], "bestPage": api["bestPage"],
                                   "total": 5469, "plans": [p for p in PLANS if p["rank"]][:limit]})
        if path == "/plans":
            if query.get("sort", "score") not in ("score", "provider", "price"):
                return self.send(400, {"error": "sort must be one of: score, provider, price"})
            words = query.get("query", "").lower().split()
            found = [p for p in PLANS if all(w in (p["provider"] + " " + p["plan"]).lower() for w in words)]
            offset, limit = int(query.get("offset", 0)), int(query.get("limit", 10))
            answer = {"total": len(found), "offset": offset, "plans": found[offset:offset + limit]}
            if query.get("api"):
                answer.update(sheetPage=APIS[0]["sheetPage"], bestPage=APIS[0]["bestPage"])
            return self.send(200, answer)
        if path == "/providers/slow":
            if SLOW["left"]:
                SLOW["left"] -= 1
                return self.send(429, {"error": "too many calls"}, {"Retry-After": "1"})
            path = "/providers/bright-data"
        if path == "/providers/busy":
            return self.send(429, {"error": "too many calls"}, {"Retry-After": "1"})
        if path == "/providers/bright-data":
            return self.send(200, {"provider": "Bright Data", "slug": "bright-data", "website": "https://brightdata.com", "apis": [
                {"api": "Employee email", "slug": "email-finder", "rank": 3, "bestPage": APIS[0]["bestPage"],
                 "plans": [PLANS[2], {**PLANS[2], "plan": "Scale", "billing": "monthly", "pay": 499, "termMonths": 1,
                                      "score": 61.0, "perThousand": 1.3}]},
                {"api": "Company profile", "slug": "linkedin-company-data", "rank": None, "bestPage": APIS[2]["bestPage"],
                 "plans": [{**PLANS[2], "api": "Company profile", "billing": "yearly", "pay": 1200, "termMonths": 12}]},
            ]})
        if path.startswith("/providers/"):
            slug = path[len("/providers/"):]
            return self.send(404, {"error": f"no provider has the slug {slug}: find one by name at /v1/plans?query=<its name>, each plan's provider"})
        if path == "/broken":
            return self.send(500, {"error": "boom"})
        self.send(404, {"error": "no such path"})


ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()
