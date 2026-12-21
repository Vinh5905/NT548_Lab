"""Run inside the gateway Pod via kubectl exec."""
import sys
import time
import requests

mode = sys.argv[1]
base = "http://127.0.0.1:5000"
if mode == "metrics":
    for name, port in [("api-gateway", 5000), ("user-service", 5001), ("order-service", 5002)]:
        response = requests.get(f"http://{name}:{port}/metrics", timeout=5)
        response.raise_for_status()
        print(name, "/metrics")
        for prefix in ("http_requests_total{", "http_request_duration_seconds_count{"):
            print(next(line for line in response.text.splitlines() if line.startswith(prefix)))
    sys.exit()

if mode == "demo":
    user = requests.post(base + "/users", json={"name": "Lab Three", "email": "lab3@example.org"}, timeout=8)
    user.raise_for_status()
    print(user.text)
    order = requests.post(base + "/orders", json={"user_id": user.json()["id"], "item": "Book", "price": 12}, timeout=8)
    order.raise_for_status()
    print(order.text)
    sys.exit()

paths = {"normal": ["/users", "/orders"], "error": ["/demo/error"], "slow": ["/demo/slow"]}
end = time.monotonic() + int(sys.argv[2])
while time.monotonic() < end:
    for path in paths[mode]:
        try:
            result = requests.get(base + path, timeout=8)
            print(path, result.status_code, round(result.elapsed.total_seconds(), 3), "s")
        except requests.RequestException as exc:
            print(exc)
    time.sleep(0.8 if mode == "normal" else 0.15)
