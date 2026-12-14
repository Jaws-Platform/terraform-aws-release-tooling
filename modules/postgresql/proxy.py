"""REST API Gateway IAM event to Beacon's mutually authenticated HTTPS origin."""

import base64
import http.client
import json
import os
import re
import ssl
from pathlib import Path
from tempfile import TemporaryDirectory

import boto3


PROJECT_OPERATIONS = r"/v1/projects/[A-Za-z0-9][A-Za-z0-9_.-]{0,127}/operations"
OPERATION = PROJECT_OPERATIONS + r"/[a-f0-9-]{36}"
# What CI and an owner need from outside the Tooling network. The Worker's routes are never public.
PUBLIC = {"GET": re.compile(OPERATION), "POST": re.compile(f"{PROJECT_OPERATIONS}|{OPERATION}/(?:approval|cancel|retry)")}
PATH = re.compile(PROJECT_OPERATIONS + r"(?:/[a-f0-9-]{36}(?:/(?:events|cancel|approval|retry|claim|report))?)?")
CANARY = re.compile(r"/v1/projects/[A-Za-z0-9][A-Za-z0-9_.-]{0,127}/operations/"
                    r"[a-f0-9-]{36}/canary/(?P<action>wake|claim|report)")
PRINCIPAL = re.compile(r"AROA[A-Z0-9]{12,28}:[A-Za-z0-9_+=,.@-]{2,64}")


def response(code, error):
    return {"statusCode": code, "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"error": error})}


def origin_tls():
    secret = boto3.client("secretsmanager").get_secret_value(SecretId=os.environ["PROXY_TLS_SECRET"])
    material = json.loads(secret["SecretString"])
    context = ssl.create_default_context(cadata=material["server_ca"])
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    with TemporaryDirectory() as directory:
        pem = Path(directory) / "proxy.pem"
        pem.write_text(material["client_pem"])
        context.load_cert_chain(pem)
    return context


def handler(event, _context):
    # IAM on the REST API authenticates callers. Never copy client headers into the origin request.
    request = event.get("requestContext", {})
    identity = request.get("identity", {})
    principal = identity.get("caller") or ""
    public_api = os.environ.get("PUBLIC_API_ID")
    is_public = bool(public_api and request.get("apiId") == public_api)
    is_private = (request.get("apiId") == os.environ["API_ID"]
                  and identity.get("vpceId") == os.environ["API_ENDPOINT"])
    if (not (is_private or is_public) or request.get("stage") != os.environ["API_STAGE"]
            or not PRINCIPAL.fullmatch(principal)):
        return response(403, "forbidden")

    method, path = event.get("httpMethod"), event.get("path", "")
    if is_public and not (method in PUBLIC and PUBLIC[method].fullmatch(path)):
        return response(404, "route_not_found")
    canary = CANARY.fullmatch(path) if method == "POST" else None
    if method not in {"GET", "POST"} or not (PATH.fullmatch(path) or canary) or event.get("queryStringParameters"):
        return response(404, "route_not_found")
    try:
        body = (event.get("body") or "").encode()
        if event.get("isBase64Encoded"):
            body = base64.b64decode(body, validate=True)
    except (AttributeError, ValueError):
        return response(400, "invalid_request")
    if len(body) > 16384 or (method == "GET" and body):
        return response(400, "invalid_request")

    timeout = 24 if canary and canary["action"] == "wake" else 6
    origin = http.client.HTTPSConnection(os.environ["BEACON_HOST"], 8443, timeout=timeout, context=origin_tls())
    try:
        origin.request(method, path, body, {"Content-Type": "application/json", "X-JAWS-Principal": principal})
        reply = origin.getresponse()
        payload = reply.read(1024 * 1024 + 1)
        if len(payload) > 1024 * 1024:
            return response(502, "origin_response_too_large")
        return {"statusCode": reply.status, "headers": {"Content-Type": "application/json"}, "body": payload.decode()}
    except (OSError, http.client.HTTPException, UnicodeError):
        return response(502, "origin_unavailable")
    finally:
        origin.close()
