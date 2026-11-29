#!/usr/bin/env python3
"""端到端测试：模拟 TUST 双网关，验证 tust-auth 完整认证流程。

用 -I 运行，避免从当前目录导入被投毒的模块。
"""
import http.server, json, socketserver, sys, threading, base64, urllib.parse
from pathlib import Path
from time import sleep

STATE = {"config_calls": [], "login_calls": [], "page_calls": 0}

DRCOM = "127.0.0.1"
PORTAL = "127.0.0.2"
PROBE_MODE = Path("probe-mode")


def record(event):
    with open("mock.requests", "a", encoding="utf-8") as requests:
        requests.write(event + "\n")

PC_JS = r'''var carrier="校园联通 @lt";
var bodyContent="<form><input name=\"DDDDD\">
<select name=\"ISP_select\">
<option value=\"-1\">请选择运营商</option>
<option value=\"\">校园网</option>
<option value=\"@unicom\">中国联通</option>
<option value=\"@cmcc\">中国移动</option>
<option value=\"@telecom\">中国电信</option>
</select></form>";'''


def make_handler(method, login_delay):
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

            if path in ("/generate_204", "/redirect"):
                mode = PROBE_MODE.read_text().strip()
                if mode == "online":
                    self._send(204, "")
                elif mode == "body":
                    self._send(200, "<html>portal</html>", "text/html")
                elif mode == "error":
                    self._send(503, "probe unavailable", "text/plain")
                else:
                    gateway = PORTAL if method == 1 else DRCOM
                    self._send(302, "", headers={
                        "Location": f"http://{gateway}/?wlanuserip=10.48.3.211"
                    })
                return

            if path == "/online":
                self._send(200, "ok", "text/plain")
                return

            if path == "/connecttest.txt":
                self._send(200, "Microsoft Connect Test", "text/plain")
                return

            if path == "/page/loadConfig" or path == "/eportal/portal/page/loadConfig":
                STATE["config_calls"].append({"method": method, "q": q})
                ip_b64 = q.get("wlan_user_ip", [""])[0]
                try:
                    ip = base64.b64decode(ip_b64).decode()
                except Exception:
                    ip = "DECODE-FAIL"
                data = {
                    "login_method": str(method),
                    "program_index": "drcom",
                    "page_index": "pc",
                    "account_prefix": 1,
                    "enable_r3": 0,
                    "en_md5": 0,
                    "account_suffix": "@unicom",
                    "_decoded_ip": ip,
                }
                self._send(200, "dr1001(" + json.dumps({"code": 1, "data": data}) + ")")
                return

            if path.startswith("/extern/") and path.endswith("/pc.js"):
                self._send(200, PC_JS, "application/javascript")
                return

            if path in ("/drcom/login", "/eportal/portal/login"):
                portal = path == "/eportal/portal/login"
                password_field = "user_password" if portal else "upass"
                STATE["login_calls"].append({"method": int(portal), "q": q, "path": path})
                record("login-start")
                sleep(login_delay)
                ok = q.get(password_field, [""])[0] == "secret123"
                if ok:
                    PROBE_MODE.write_text("online\n")
                body = json.dumps({
                    "result": ("ok" if portal else "1") if ok else "0",
                    "msg": "认证成功" if ok else "密码错误",
                })
                record("login-end")
                self._send(200, f"dr1005({body})" if portal else body)
                return

            if path == "/":
                STATE["page_calls"] += 1
                self._send(200, "<html><script>v4ip='10.48.3.211';</script></html>",
                           "text/html")
                return

            self._send(404, "not found", "text/plain")

    return H


class GatewayServer(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True


def serve(host, port, method, login_delay):
    srv = GatewayServer((host, port), make_handler(method, login_delay))
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv


if __name__ == "__main__":
    which = sys.argv[1] if len(sys.argv) > 1 else "portal"
    http_port = int(sys.argv[2]) if len(sys.argv) > 2 else 80
    eportal_port = int(sys.argv[3]) if len(sys.argv) > 3 else 801
    login_delay = float(sys.argv[4]) if len(sys.argv) > 4 else 0
    method = int(which == "portal")
    host = PORTAL if method else DRCOM
    if not PROBE_MODE.exists():
        PROBE_MODE.write_text("redirect\n")
    for port in (http_port, eportal_port, 8080):
        serve(host, port, method, login_delay)
    print(f"mock {which} up", flush=True)
    threading.Event().wait()
