import importlib.util
import os
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

FILE = Path(__file__).resolve().parents[1] / "modules/postgresql/proxy.py"
spec = importlib.util.spec_from_file_location("private_proxy", FILE)
proxy = importlib.util.module_from_spec(spec)
with patch.dict(sys.modules, {"boto3": Mock()}):
    spec.loader.exec_module(proxy)


class CanaryProxyTest(unittest.TestCase):
    def test_canary_paths_use_the_verified_iam_identity(self):
        env = {"API_ID": "fixture", "API_STAGE": "control", "API_ENDPOINT": "vpce-fixture", "BEACON_HOST": "fixture.local"}
        actor = "AROAABCDEFGHIJKLMN12:fixture-session"
        event = {
            "httpMethod": "POST",
            "path": "/v1/projects/orchard/operations/12345678-1234-1234-1234-123456789abc/canary/wake",
            "requestContext": {"apiId": "fixture", "stage": "control",
                               "identity": {"caller": actor, "vpceId": "vpce-fixture"}},
            "headers": {"X-JAWS-Principal": "forged"}, "body": "{}",
        }
        origin = Mock()
        origin.getresponse.return_value = SimpleNamespace(status=202, read=lambda _: b"{}")
        context = Mock()
        with patch.dict(os.environ, env), patch.object(proxy, "origin_tls", return_value=context), patch.object(
                proxy.http.client, "HTTPSConnection", return_value=origin) as connection:
            self.assertEqual(proxy.handler(event, None)["statusCode"], 202)
            connection.assert_called_once_with("fixture.local", 8443, timeout=24, context=context)
            self.assertEqual(origin.request.call_args.args[3]["X-JAWS-Principal"], actor)
            self.assertEqual(proxy.handler(event | {"httpMethod": "GET"}, None)["statusCode"], 404)
            self.assertEqual(proxy.handler(event | {"path": event["path"] + "/extra"}, None)["statusCode"], 404)
            for action in ("claim", "report"):
                self.assertEqual(proxy.handler(event | {"path": event["path"].removesuffix("wake") + action}, None)["statusCode"], 202)
                self.assertEqual(connection.call_args.kwargs["timeout"], 6)
