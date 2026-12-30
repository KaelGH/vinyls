"""API of the record catalogue, for the Vinyls app. Plain HTTP: the cluster ends TLS in front of it.

GET  /api/v0r1/releases?barcode=…                              every pressing with this barcode
GET  /api/v0r1/releases?q=…&format=vinyl|cd&artist=1&offset=0  25 releases, best known albums first
GET  /api/v0r1/releases/<id>/tracks                            track list
GET  /api/v0r1/challenge, POST …/attest, POST …/token          access, see attest.py
GET  /health                                                   for the cluster

CATALOG_FOLDER  filled by update.py: current/catalog.db and current/tracks.db (/data)
CATALOG_APP     <team ID>.<bundle ID> of the only app allowed
CATALOG_SECRET  32 random bytes in hexadecimal, the same for every instance
CATALOG_OPEN=1  instead of the last two: answers anyone, to try it locally
"""
import json
import os
import re
import sqlite3
import sys

from starlette.applications import Starlette
from starlette.exceptions import HTTPException
from starlette.middleware import Middleware
from starlette.middleware.gzip import GZipMiddleware
from starlette.responses import JSONResponse
from starlette.routing import Mount, Route

import catalog
from attest import Gate, Refused

VERSION = "/api/v0r1"
PUBLIC = {"/health"} | {f"{VERSION}/{path}" for path in ("challenge", "attest", "token")}
MAX_BODY = 32_768


def gate_from_environment():
    if os.environ.get("CATALOG_OPEN") == "1":
        return None
    secret = bytes.fromhex(os.environ["CATALOG_SECRET"])
    if len(secret) < 32:
        raise SystemExit("CATALOG_SECRET is too short: openssl rand -hex 32")
    return Gate(os.environ["CATALOG_APP"], secret)


gate = gate_from_environment()


class Access:
    """Everything is closed, but what is listed in PUBLIC."""

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if gate and scope["type"] == "http" and scope["path"] not in PUBLIC:
            token = dict(scope["headers"]).get(b"authorization", b"").decode("latin-1").removeprefix("Bearer ")
            if not gate.admits(token):
                return await JSONResponse({"error": "unauthorized"}, 401)(scope, receive, send)
        await self.app(scope, receive, send)


def releases(request):
    query = request.query_params
    if re.fullmatch(r"[0-9]{6,14}", query.get("barcode", "")):
        return JSONResponse(catalog.by_barcode(int(query["barcode"])))
    offset = query.get("offset", "0")
    if not query.get("q", "").strip() or not re.fullmatch(r"[0-9]{1,6}", offset):
        raise HTTPException(400)
    return JSONResponse(catalog.by_text(query["q"][:200], query.get("format"), "artist" in query, int(offset)))


def tracks(request):
    return JSONResponse(catalog.track_list(request.path_params["id"]))


def health(request):
    if not catalog.installed().exists():
        return JSONResponse({"status": "waiting for the first update"})
    for name in ("catalog", "tracks"):
        catalog.database(name).execute("SELECT 1 FROM sqlite_master").fetchone()
    return JSONResponse({"status": "ok"})


async def challenge(request):
    return JSONResponse(gate.challenge())


async def attest(request):
    return JSONResponse(gate.attest(await body(request)))


async def token(request):
    return JSONResponse(gate.renew(await body(request)))


async def body(request):
    data = b""
    async for chunk in request.stream():
        data += chunk
        if len(data) > MAX_BODY:
            raise HTTPException(413)
    try:
        return json.loads(data)
    except ValueError:
        raise HTTPException(400)


def failed(request, error):
    print(type(error).__name__, error, file=sys.stderr)
    if getattr(error, "sqlite_errorcode", None) == sqlite3.SQLITE_INTERRUPT:
        return JSONResponse({"error": "slow"}, 504)
    return JSONResponse({"error": "unavailable"}, 503)


routes = [Route("/releases", releases), Route("/releases/{id:int}/tracks", tracks)]
if gate:
    routes += [
        Route("/challenge", challenge),
        Route("/attest", attest, methods=["POST"]),
        Route("/token", token, methods=["POST"]),
    ]

app = Starlette(
    routes=[Route("/health", health), Mount(VERSION, routes=routes)],
    middleware=[Middleware(Access), Middleware(GZipMiddleware)],
    exception_handlers={
        HTTPException: lambda request, error: JSONResponse({"error": error.detail}, error.status_code),
        Refused: lambda request, error: JSONResponse({"error": "refused"}, 403),
        sqlite3.Error: failed,
    },
)
