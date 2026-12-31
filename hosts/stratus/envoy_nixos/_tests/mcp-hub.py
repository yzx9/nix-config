"""Exercise Envoy itself against isolated loopback OAuth and MCP fixtures."""

import base64
import json
import subprocess
import sys
import threading
import time
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote_plus

client_id = "test+id"
client_secret = "example+secret&key=value"
version = "2025-06-18"
granted = threading.Event()
requests = []


class Backend(BaseHTTPRequestHandler):
    def read_body(self):
        if self.headers.get("Transfer-Encoding") != "chunked":
            return self.rfile.read(int(self.headers["Content-Length"]))
        chunks = []
        while size := int(self.rfile.readline(), 16):
            chunks.append(self.rfile.read(size))
            self.rfile.readline()
        self.rfile.readline()
        return b"".join(chunks)

    def reply(self, status, obj, session=None, sse=False):
        data = json.dumps(obj).encode() if obj is not None else b""
        if sse:
            data = (
                b'data: {"jsonrpc":"2.0","method":"notifications/message","params":{}}\n\n'
                + b"event: message\ndata: "
                + data
                + b"\n\n"
            )
        self.send_response(status)
        self.send_header(
            "Content-Type", "text/event-stream" if sse else "application/json"
        )
        self.send_header("Content-Length", str(len(data)))
        if session:
            self.send_header("Mcp-Session-Id", session)
        self.end_headers()
        self.wfile.write(data)

    def token(self, body):
        expected = {
            "grant_type": ["client_credentials"],
            "scope": ["read status"],
            "resource": ["http://127.0.0.1:18901/private"],
        }
        if self.path == "/token/basic":
            pair = f"{quote_plus(client_id)}:{quote_plus(client_secret)}"
            encoded = base64.b64encode(pair.encode()).decode()
            assert self.headers.get_all("Authorization") == [f"Basic {encoded}"]
        else:
            assert "Authorization" not in self.headers
            expected.update(client_id=[client_id], client_secret=[client_secret])
        assert parse_qs(body.decode(), keep_blank_values=True) == expected
        grant = {
            "access_token": "fixture",
            "expires_in": 3600,
            "token_type": "Bearer",
            "scope": "status read",
        }
        if self.server.bad_grants:
            status, fields = self.server.bad_grants.pop(0)
            self.reply(status, grant | {"access_token": "DO-NOT-LOG"} | fields)
            return
        self.reply(200, grant)
        granted.set()

    def do_POST(self):
        body = self.read_body()
        if self.path == self.server.token_path:
            return self.token(body)
        req = json.loads(body)
        method = req["method"]
        mode = self.server.mode
        requests.append((self.path, dict(self.headers.items()), req))
        msg = {"jsonrpc": "2.0", "id": req.get("id")}
        if mode == "error":
            return self.reply(
                200, msg | {"error": {"code": -32000, "message": "failed"}}
            )
        if mode == "unauthorized":
            return self.reply(401, None)
        if mode == "expired":
            return self.reply(404, None)
        if method == "initialize":
            msg["result"] = {
                "protocolVersion": version,
                "serverInfo": {"name": "mock", "version": "1"},
                "capabilities": {"tools": {}},
            }
            return self.reply(200, msg, session=self.path[1:] + "-session", sse=True)
        if method == "tools/list":
            cursor = req.get("params", {}).get("cursor")
            name = "read" if not cursor else "more"
            msg["result"] = {
                "tools": []
                if mode == "empty"
                else [{"name": name, "inputSchema": {"type": "object"}}]
            }
            if mode == "cycle" or (mode == "paged" and not cursor):
                msg["result"]["nextCursor"] = "page-2"
        elif method == "tools/call":
            assert req["params"]["name"] == "read"
            if mode == "slow":
                time.sleep(5.5)
            msg["result"] = {"content": [{"type": "text", "text": self.path}]}
            if mode == "tool-error":
                msg["result"].update(
                    isError=True,
                    structuredContent={"code": "DOT_OPERATION_FAILED", "status": 200},
                )
        else:
            return self.reply(202, None)
        self.reply(200, msg)


def exercise(launcher, token_path, multiple=False):
    backend.token_path = token_path
    backend.mode = "normal"
    backend.bad_grants = []
    if multiple:
        # A malformed response must be redacted and retried; an over-grant
        # must not be installed in the injector even for a moment.
        backend.bad_grants = [
            (400, {}),
            (200, {"expires_in": {}}),
            (200, {"scope": "read status write"}),
        ]
    granted.clear()
    requests.clear()
    headers = {
        "Content-Type": "application/json",
        "Accept": "application/json, text/event-stream",
        "Authorization": "Bearer untrusted",
        "X-Forwarded-For": "127.0.0.1",
    }

    def call(
        method,
        params,
        *,
        origin=None,
        source="127.0.0.1",
        path="/mcp",
        expect=200,
        rpc_id=1,
    ):
        # Put the routing fields after potentially large arguments.
        request = {"jsonrpc": "2.0", "params": params, "method": method}
        if expect != 202:
            request["id"] = rpc_id
        conn = HTTPConnection(
            "127.0.0.1", 18900, timeout=15, source_address=(source, 0)
        )
        conn.request(
            "POST",
            path,
            json.dumps(request),
            headers | ({"Origin": origin} if origin else {}),
        )
        response = conn.getresponse()
        body = response.read()
        conn.close()
        assert response.status == expect, (method, response.status, body[:300])
        if session := response.getheader("Mcp-Session-Id"):
            headers["Mcp-Session-Id"] = session
        if expect == 200:
            msg = json.loads(body)
            assert msg["id"] == rpc_id, (method, msg["id"], rpc_id)
            return msg["result"]

    log = Path("envoy.log")
    with log.open("wb") as output:
        proc = subprocess.Popen([launcher, "127.0.0.1", "127.0.0.1"], stderr=output)
    try:
        assert granted.wait(15), "No valid token request"
        for _ in range(100):
            try:
                call("initialize", {}, source="127.0.0.2", expect=403)
                break
            except ConnectionRefusedError:
                time.sleep(0.05)
        else:
            raise AssertionError("No MCP listener")
        call("initialize", {}, origin="https://example.org", expect=403)
        call("initialize", {}, path="/other", expect=403)
        assert not requests
        init = {
            "protocolVersion": version,
            "capabilities": {},
            "clientInfo": {"name": "test", "version": "1"},
        }
        backend.mode = "error"
        call("initialize", init, expect=500)
        backend.mode = "normal"
        call("initialize", init, rpc_id="init-id")
        assert headers.get("Mcp-Session-Id"), "lost session after interim SSE event"
        headers["MCP-Protocol-Version"] = version
        call("notifications/initialized", {}, expect=202)
        call("ping", {}, rpc_id="ping-id")
        expected = (
            {"private__read": "/private", "public__read": "/public"}
            if multiple
            else {"read": "/private"}
        )
        tools = {
            tool["name"] for tool in call("tools/list", {}, rpc_id="list-id")["tools"]
        }
        assert tools == set(expected), tools
        for name, target in expected.items():
            args = {"text": name, "large": "x" * 1100000, "number": 9007199254740993}
            before = len(requests)
            result = call(
                "tools/call", {"arguments": args, "name": name}, rpc_id="call-id"
            )
            assert result["content"][0]["text"] == target
            assert (
                len(requests) == before + 1
                and requests[-1][2]["params"]["arguments"] == args
            )
        backend.mode = "paged"
        tools = {t["name"] for t in call("tools/list", {})["tools"]}
        assert tools == set(expected) | {
            key.replace("read", "more") for key in expected
        }, tools
        backend.mode = "empty"
        assert call("tools/list", {})["tools"] == []
        for mode in ("unauthorized", "error", "cycle"):
            backend.mode = mode
            call("tools/list", {}, expect=502)
        params = {"name": next(iter(expected)), "arguments": {}}
        backend.mode = "expired"
        call("tools/call", params, expect=404)
        call("tools/list", {}, expect=404)
        backend.mode = "tool-error"
        before = len(requests)
        assert (
            call("tools/call", params)["isError"] is True
            and len(requests) == before + 1
        )
        if multiple:
            backend.mode = "slow"
            for name in expected:
                call("tools/call", {"name": name, "arguments": {}})
        for path, fields, req in requests:
            lower = {k.lower(): v for k, v in fields.items()}
            assert lower.get("authorization") == (
                "Bearer fixture" if path == "/private" else None
            )
            if req["method"] in ("tools/list", "tools/call"):
                assert lower.get("mcp-protocol-version") == version, lower
                assert lower.get("mcp-session-id") == path[1:] + "-session", lower
        assert client_secret not in Path("envoy.json").read_text()
    finally:
        proc.terminate()
        proc.wait(timeout=5)
        logs = log.read_text()
        assert "DO-NOT-LOG" not in logs and client_secret not in logs
        errors = [
            line
            for line in logs.splitlines()
            if "[lua]" in line or "[critical]" in line
        ]
        assert not errors, errors[:3]


Path("private").write_text(
    json.dumps(
        {"client_id": client_id, "client_secret": client_secret, "scope": "read status"}
    )
)
with ThreadingHTTPServer(("127.0.0.1", 18901), Backend) as backend:
    threading.Thread(target=backend.serve_forever, daemon=True).start()
    exercise(sys.argv[1], "/token")
    exercise(sys.argv[2], "/token/basic")
    exercise(sys.argv[3], "/token/basic", multiple=True)
