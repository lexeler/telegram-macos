import http.server, json, os, random, subprocess, sys, tempfile, threading

old, new, count = sys.argv[1], sys.argv[2], int(sys.argv[3])
same_system = "--same-system" in sys.argv
rng = random.Random(int(os.environ.get("SEED", "1")))
NUMBERS = ["4242424242424242", "4000056655665556", "5555555555554444", "2223003122003222", "378282246310005", "6011111111111117",
           "3056930009020004", "36227206271667", "3566002020360505", "6200000000000005", "4000000000000002", "4000000000000069", ""]
LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcxyz0189 -._~:/?#[]@!$&'()*+,;=%\"<>\\^`{|}\n\u00c5\u00df\u0416\u4e2d\u05d0e\u0301\U0001f474\U0001f3fb\U0001f468\u200d\U0001f469\u200d\U0001f467\U0001f1f8\U0001f1ea"
TYPES = ["card_error"] * 6 + ["api_error", "invalid_request_error", "authentication_error", "rate_limit_error", ""]
CODES = ["incorrect_number", "invalid_number", "invalid_expiry_month", "invalid_expiry_year", "invalid_cvc", "expired_card", "incorrect_cvc", "card_declined",
         "processing_error", "missing", "new_code"]
BRANDS = ["Visa", "American Express", "MasterCard", "Discover", "JCB", "Diners Club", "UnionPay", "Unknown", "visa", "MASTERCARD", ""]

def words(limit): return "".join(rng.choice(LETTERS) for _ in range(rng.randint(0, limit)))

def drop(fields, chance):
    for key in list(fields):
        if rng.random() < chance:
            if rng.random() < 0.5: del fields[key]
            else: fields[key] = None
    return fields

def card():
    fields = {"key": "pk_test_" + "".join(rng.choice("abcXYZ019") for _ in range(24)), "number": rng.choice(NUMBERS), "month": "%02d" % rng.randint(0, 13),
              "year": "%02d" % rng.randint(0, 99), "cvc": "".join(rng.choice("0123456789") for _ in range(rng.choice([0, 3, 3, 4])))}
    for key, limit in (("name", 120), ("country", 2), ("zip", 12)):
        if rng.random() < 0.6: fields[key] = words(limit)
    return fields

def answer():
    kind = rng.random()
    if kind < 0.5:
        token = {"id": "tok_%d" % rng.randrange(10**9), "object": "token", "livemode": rng.random() < 0.5, "created": rng.randrange(2 * 10**9), "used": False, "type": "card"}
        token["card"] = drop({"id": "card_1", "brand": rng.choice(BRANDS), "last4": "%04d" % rng.randrange(10**4), "exp_month": 8, "exp_year": 2031, "funding": "credit",
                              "country": "US", "name": words(20), "dynamic_last4": None}, 0.03)
        return 200, json.dumps(drop(token, 0.03))
    if kind < 0.93:
        error = {"message": words(60) or "Declined", "type": rng.choice(TYPES), "param": rng.choice(["number", "exp_month"]), "code": rng.choice(CODES)}
        for key in list(error):
            if rng.random() < 0.05: del error[key]
        return rng.choice([400, 401, 402, 429, 500]), json.dumps({"error": error})
    return rng.choice([200, 500, 502]), rng.choice(["", "{", "<html></html>", "{}", '{"id": "tok_1"}'])

cards = [card() for _ in range(count)]
answers = [answer() for _ in range(count)]
seen = []

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.0"
    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        status, text = answers[len(seen)]
        seen.append((self.command, self.path, {name.lower(): value for name, value in self.headers.items()}, body))
        data = text.encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def log_message(self, *_): pass

def run(program):
    global seen
    seen = []
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with tempfile.TemporaryDirectory() as folder:
        source, target = folder + "/cards.json", folder + "/results.json"
        with open(source, "w") as handle: json.dump(cards, handle)
        subprocess.run([program, str(server.server_address[1]), source, target], check=True)
        with open(target) as handle: results = json.load(handle)
    server.shutdown()
    return seen, results

def comparable(request):
    method, path, headers, body = request
    headers = {name: value for name, value in headers.items() if name not in ("host", "user-agent")}
    headers["x-stripe-user-agent"] = json.loads(headers["x-stripe-user-agent"])
    if not same_system:
        details = headers["x-stripe-user-agent"]
        details["os_version"] = bool(details["os_version"])
        for name in list(headers):
            if name in ("accept", "accept-encoding", "accept-language", "connection"): del headers[name]
    return method, path, headers, body

(old_requests, old_results), (new_requests, new_results) = run(old), run(new)
assert len(old_requests) == len(new_requests) == len(old_results) == len(new_results) == count, (len(old_requests), len(new_requests))
different = {"requests": 0, "bodies": 0, "results": 0}
for index in range(count):
    a, b = comparable(old_requests[index]), comparable(new_requests[index])
    c, d = old_results[index], new_results[index]
    if not same_system and c.get("given") is None: c, d = [{k: v for k, v in r.items() if k != "shown"} for r in (c, d)]
    different["bodies"] += a[3] != b[3]
    different["requests"] += a[:3] != b[:3]
    different["results"] += c != d
    if a != b or c != d:
        if sum(different.values()) < 6: print(index, a, b, answers[index], c, d, sep="\n  ")
kinds = {}
for result in new_results:
    kind = "token" if "id" in result else "no card" if not result else "%s %s" % (result["domain"], result["code"])
    kinds[kind] = kinds.get(kind, 0) + 1
print(count, "cards; different:", different, "; answers:", kinds)
sys.exit(any(different.values()))
