from unittest.mock import Mock

import pytest

from services.order_service.order_service import clients, create_app


@pytest.fixture
def order_client():
    app = create_app(testing=True)
    return app.test_client()


def test_create_order_includes_user_details(order_client, monkeypatch):
    monkeypatch.setenv("USER_SERVICE_URL", "http://user-service.test")
    monkeypatch.setenv("REQUEST_TIMEOUT_SECONDS", "2")

    user_response = Mock(status_code=200)
    user_response.json.return_value = {
        "id": 7,
        "name": "Demo Lab 02",
        "email": "demo.lab02@example.com",
    }

    get_user = Mock(return_value=user_response)
    monkeypatch.setattr(clients.requests, "get", get_user)

    response = order_client.post(
        "/orders",
        json={"user_id": 7, "item": "Notebook", "price": 10.5},
    )

    assert response.status_code == 201
    order = response.get_json()
    assert order["user_id"] == 7
    assert order["item"] == "Notebook"
    assert order["price"] == 10.5
    assert order["user_name"] == "Demo Lab 02"
    assert order["user_email"] == "demo.lab02@example.com"
    get_user.assert_called_once_with("http://user-service.test/users/7", timeout=2.0)


def test_create_order_rejects_unknown_user(order_client, monkeypatch):
    get_user = Mock(return_value=Mock(status_code=404))
    monkeypatch.setattr(clients.requests, "get", get_user)

    response = order_client.post(
        "/orders",
        json={"user_id": 999, "item": "Notebook", "price": 10.5},
    )

    assert response.status_code == 400
    assert response.get_json()["error"]["code"] == "BAD_REQUEST"
    assert order_client.get("/orders").get_json() == []