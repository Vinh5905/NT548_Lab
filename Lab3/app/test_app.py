import os
import unittest
from unittest.mock import patch
from main import build


class TestApp(unittest.TestCase):
    @patch.dict(os.environ, LAB_DEMO="1", USER_SERVICE_URL="http://user")
    def test_metrics(self):
        for role, path, expected in [("user-service", "/users", 200),
                                     ("order-service", "/orders", 200),
                                     ("api-gateway", "/demo/error", 500)]:
            client = build(role).test_client()
            self.assertEqual(client.get("/health").status_code, 200)
            self.assertEqual(client.get(path).status_code, expected)
            metrics = client.get("/metrics").text
            self.assertIn('status="%s"' % expected, metrics)
            self.assertIn("http_request_duration_seconds_bucket", metrics)
            self.assertNotIn("/health", metrics)


if __name__ == "__main__":
    unittest.main()
