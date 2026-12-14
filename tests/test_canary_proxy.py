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
    def test_public_gateway_forwards_only_what_ci_and_owners_need(self):
        env = {"API_ID": "private", "PUBLIC_API_ID": "public", "API_STAGE": "control",
               "API_ENDPOINT": "vpce-fixture", "BEACON_HOST": "fixture.local"}
        principal = "AROAABCDEFGHIJKLMN12:hosted-ci"
        path = "/v1/projects/orchard/operations"
        request = {"apiId": "public", "stage": "control", "identity": {"caller": principal}}
        event = {"httpMethod": "POST", "path": path, "requestContext": request,
                 "headers": {"X-JAWS-Principal": "forged"}, "body": "{}"}
        origin = Mock()
        origin.getresponse.return_value = SimpleNamespace(status=202, read=lambda _: b'{"operation_id":"fixture"}')
        with patch.dict(os.environ, env), patch.object(proxy, "origin_tls", return_value=Mock()), patch.object(
                proxy.http.client, "HTTPSConnection", return_value=origin):
            self.assertEqual(proxy.handler(event, None)["statusCode"], 202)
            origin.request.assert_called_once_with("POST", path, b"{}", {
                "Content-Type": "application/json", "X-JAWS-Principal": principal,
            })
            one = path + "/12345678-1234-1234-1234-123456789abc"
            for method, route in [("GET", path), ("POST", one), ("POST", one + "/claim"), ("POST", one + "/report"),
                                  ("GET", one + "/events"), ("GET", one + "/approval"), ("POST", one + "/canary/wake"),
                                  ("DELETE", one), ("GET", one + "/")]:
                self.assertEqual(proxy.handler(event | {"httpMethod": method, "path": route, "body": ""}, None)["statusCode"], 404, route)
            for context in [request | {"identity": {}}, request | {"apiId": "private"},
                            request | {"apiId": "unknown"}, request | {"stage": "other"}]:
                self.assertEqual(proxy.handler(event | {"requestContext": context}, None)["statusCode"], 403)
            with patch.dict(os.environ, {"PUBLIC_API_ID": ""}):
                self.assertEqual(proxy.handler(event, None)["statusCode"], 403)
            self.assertEqual(origin.request.call_count, 1)
            for method, route in [("GET", one), ("POST", one + "/approval"), ("POST", one + "/cancel"), ("POST", one + "/retry")]:
                self.assertEqual(proxy.handler(event | {"httpMethod": method, "path": route, "body": ""}, None)["statusCode"], 202, route)
                self.assertEqual(origin.request.call_args.args[:2], (method, route))

    def test_private_gateway_forwards_every_operation_route(self):
        env = {"API_ID": "private", "API_STAGE": "control", "API_ENDPOINT": "vpce-fixture", "BEACON_HOST": "fixture.local"}
        one = "/v1/projects/orchard/operations/12345678-1234-1234-1234-123456789abc"
        request = {"apiId": "private", "stage": "control",
                   "identity": {"caller": "AROAABCDEFGHIJKLMN12:owner", "vpceId": "vpce-fixture"}}
        origin = Mock()
        origin.getresponse.return_value = SimpleNamespace(status=200, read=lambda _: b"{}")
        with patch.dict(os.environ, env), patch.object(proxy, "origin_tls", return_value=Mock()), patch.object(
                proxy.http.client, "HTTPSConnection", return_value=origin):
            for action in ("events", "cancel", "approval", "retry", "claim", "report"):
                event = {"httpMethod": "POST", "path": f"{one}/{action}", "requestContext": request, "body": "{}"}
                self.assertEqual(proxy.handler(event, None)["statusCode"], 200, action)
            event = {"httpMethod": "POST", "path": one + "/restart", "requestContext": request, "body": "{}"}
            self.assertEqual(proxy.handler(event, None)["statusCode"], 404)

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
