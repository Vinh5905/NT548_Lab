from time import perf_counter
from flask import Response, g, request
from prometheus_client import Counter, Histogram, CollectorRegistry, generate_latest, CONTENT_TYPE_LATEST


def instrument(app):
    registry = CollectorRegistry()
    labels = ["method", "endpoint"]
    count = Counter("http_requests_total", "HTTP responses", labels + ["status"], registry=registry)
    latency = Histogram("http_request_duration_seconds", "HTTP duration", labels, registry=registry)

    @app.before_request
    def start():
        g.started = perf_counter()

    @app.after_request
    def record(response):
        if request.path not in ("/metrics", "/health", "/ready"):
            route = request.url_rule.rule if request.url_rule else "unmatched"
            count.labels(request.method, route, str(response.status_code)).inc()
            latency.labels(request.method, route).observe(perf_counter() - g.started)
        return response

    @app.get("/metrics")
    def metrics():
        return Response(generate_latest(registry), content_type=CONTENT_TYPE_LATEST)
