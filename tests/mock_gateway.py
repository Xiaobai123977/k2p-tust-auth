#!/usr/bin/env python3
"""端到端测试：模拟 TUST 双网关，验证 tust-auth 完整认证流程。

用 -I 运行，避免从当前目录导入被投毒的模块。
"""
import http.server
import json
import socketserver
import sys
import threading
import urllib.parse
from pathlib import Path
from time import monotonic, sleep

DRCOM = "127.0.0.1"
PORTAL = "127.0.0.2"


def record(event):
    with open("mock.requests", "a", encoding="utf-8") as requests:
        requests.write(event + "\n")


def make_handler(method):
    class H(http.server.BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, *a):
            pass

        def _send(self, code, body, ctype="application/json", headers=None):
            b = body.encode() if isinstance(body, str) else body
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.send_header("Content-Length", str(len(b)))
            for k, v in (headers or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(b)

        def do_GET(self):
            path, _, qs = self.path.partition("?")
            q = urllib.parse.parse_qs(qs)
            record(path)

            if path in ("/generate_204", "/backup_204", "/redirect"):
                mode_file = "backup-mode" if path == "/backup_204" else "probe-mode"
                mode = Path(mode_file).read_text().strip()
                if mode == "online":
                    self._send(204, "")
                elif mode == "body":
                    self._send(200, "<html>portal</html>", "text/html")
                elif mode == "error-body":
                    self._send(503, "<html>portal</html>", "text/html")
                elif mode == "error":
                    self._send(503, "")
                else:
                    gateway = PORTAL if method == 1 else DRCOM
                    if mode == "other-gateway":
                        gateway = DRCOM if method == 1 else PORTAL
                    elif mode == "untrusted":
                        gateway = "127.0.0.3"
                    self._send(302, "", headers={
                        "Location": f"http://{gateway}/?wlanuserip=10.48.3.211"
                    })
                return

            if path in ("/drcom/login", "/eportal/portal/login"):
                portal = path == "/eportal/portal/login"
                if portal != bool(method):
                    self._send(404, "wrong gateway")
                    return
                password_field = "user_password" if portal else "upass"
                account_field = "user_account" if portal else "DDDDD"
                account = ",0,25000000" if portal else "25000000"
                record("login-start")
                deadline = monotonic() + 5
                while Path("hold-login").exists() and monotonic() < deadline:
                    sleep(0.02)
                ok = q.get(password_field) == ["secret123"] and q.get(account_field) == [account]
                if portal:
                    expected_ip = Path("login-ipv4").read_text().strip()
                    ok = ok and q.get("wlan_user_ip") == [expected_ip]
                response = {"result": 0, "msg": "认证参数错误"}
                if ok and Path("already-online").exists():
                    response = {"result": 0, "ret_code": 2, "msg": "已经在线"}
                elif ok:
                    response = {"result": "ok" if portal else 1, "msg": "认证成功"}
                body = json.dumps(response)
                record("login-end")
                self._send(200, f"dr1005({body})" if portal else body)
                return

            if path == "/":
                self._send(200, "<html><script>v4ip='10.48.3.211';</script></html>",
                           "text/html")
                return

            self._send(404, "not found", "text/plain")

    return H


class GatewayServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def serve(host, port, method):
    srv = GatewayServer((host, port), make_handler(method))
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


if __name__ == "__main__":
    which = sys.argv[1] if len(sys.argv) > 1 else "portal"
    http_port = int(sys.argv[2]) if len(sys.argv) > 2 else 80
    eportal_port = int(sys.argv[3]) if len(sys.argv) > 3 else 801
    method = int(which == "portal")
    host = PORTAL if method else DRCOM
    for port in (http_port, eportal_port, 8080):
        serve(host, port, method)
    print(f"mock {which} up", flush=True)
    threading.Event().wait()
