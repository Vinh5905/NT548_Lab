import pytest

from services.user_service.user_service import create_app


@pytest.fixture
def user_client():
    app = create_app(testing=True)
    return app.test_client()


def test_create_and_get_user(user_client):
    response = user_client.post(
        "/users",
        json={"name": "Demo Lab 02", "email": "demo.lab02@example.com"},
    )

    assert response.status_code == 201
    user = response.get_json()
    assert user["name"] == "Demo Lab 02"
    assert user["email"] == "demo.lab02@example.com"

    lookup = user_client.get(f"/users/{user['id']}")

    assert lookup.status_code == 200
    assert lookup.get_json() == user


def test_create_user_rejects_invalid_email(user_client):
    response = user_client.post(
        "/users",
        json={"name": "Demo Lab 02", "email": "invalid-email"},
    )

    assert response.status_code == 400
    assert response.get_json()["error"]["code"] == "BAD_REQUEST"
    assert user_client.get("/users").get_json() == []