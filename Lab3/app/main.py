import os
import time

import requests
from flask import Flask, Response, request
from metrics import instrument
from services.user_service.user_service import create_app as users
from services.order_service.order_service import create_app as orders


def gateway():
    app = Flask(__name__)

    @app.get("/health")
    def health():
        return {"status": "ok"}

    @app.route("/users", methods=["GET", "POST"])
    @app.get("/users/<int:item>")
    @app.route("/orders", methods=["GET", "POST"])
    @app.get("/orders/<int:item>")
    def forward(item=None):
        key = "USER_SERVICE_URL" if request.path.startswith("/users") else "ORDER_SERVICE_URL"
        try:
            result = requests.request(request.method, os.environ[key] + request.path,
                                      data=request.get_data(), params=request.args,
                                      headers={"Content-Type": request.content_type or "application/json"},
                                      timeout=5, allow_redirects=False)
        except requests.RequestException:
            return {"error": "backend unavailable"}, 502
        return Response(result.content, result.status_code, content_type=result.headers.get("Content-Type"))

    if os.getenv("LAB_DEMO") == "1":
        @app.get("/demo/error")
        def error():
            return {"demo": "error"}, 500

        @app.get("/demo/slow")
        def slow():
            time.sleep(2)
            return {"demo": "slow"}

    return app


def build(role):
    app = {"api-gateway": gateway, "user-service": users, "order-service": orders}[role]()
    instrument(app)
    return app


if __name__ == "__main__":
    build(os.environ["ROLE"]).run(host="0.0.0.0", port=int(os.environ["PORT"]))
