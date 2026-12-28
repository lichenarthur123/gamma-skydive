#!/usr/bin/env python3
"""Serve the vendored Skydive-Arena visual tasks and collect their result JSON."""
import argparse
import json
import os
import sys
import tempfile
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit


INJECT_PAGES = {"/cups.html", "/penguin.html"}


class Handler(SimpleHTTPRequestHandler):
    result_path = ""
    token = ""

    def log_message(self, fmt, *args):
        sys.stderr.write("%s - %s\n" % (self.address_string(), fmt % args))

    def _authorized(self):
        return not self.token or self.headers.get("X-Arena-Token", "") == self.token

    def _injected_page(self, path):
        file_path = os.path.join(self.directory, path.lstrip("/"))
        with open(file_path, "r", encoding="utf-8") as handle:
            html = handle.read()
        script = (
            "<script>(function(){var t=%s;var f=window.fetch.bind(window);"
            "window.fetch=function(u,o){var s=String(u&&u.url||u);"
            "if(s.indexOf('/__result')>=0||s.indexOf('/__log')>=0){o=o||{};"
            "var h=new Headers(o.headers||{});h.set('X-Arena-Token',t);o.headers=h;}"
            "return f(u,o);};})();</script>"
        ) % json.dumps(self.token)
        if "</head>" in html:
            html = html.replace("</head>", script + "</head>", 1)
        else:
            html = script + html
        return html.encode("utf-8")

    def do_GET(self):
        path = urlsplit(self.path).path
        if path == "/__health":
            body = b"ok"
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if path in INJECT_PAGES:
            try:
                body = self._injected_page(path)
            except OSError:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)
            return
        super().do_GET()

    def _append_log(self, payload):
        log_path = self.result_path + ".log"
        directory = os.path.dirname(log_path) or "."
        os.makedirs(directory, exist_ok=True)
        with open(log_path, "a", encoding="utf-8") as handle:
            handle.write(json.dumps(payload, ensure_ascii=False) + "\n")

    def do_POST(self):
        path = urlsplit(self.path).path
        if path not in ("/__log", "/__result"):
            self.send_error(404)
            return
        if not self._authorized():
            self.send_error(403)
            return
        if path == "/__log":
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if length <= 0 or length > 64 * 1024:
                    raise ValueError("invalid body length")
                payload = json.loads(self.rfile.read(length).decode("utf-8"))
                self._append_log(payload)
                self.send_response(204)
                self.end_headers()
            except Exception as error:  # noqa: BLE001 - best-effort diagnostics
                self.log_message("log rejected: %s", error)
                self.send_error(400)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > 4 * 1024 * 1024:
                raise ValueError("invalid body length")
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            directory = os.path.dirname(self.result_path) or "."
            os.makedirs(directory, exist_ok=True)
            fd, temp = tempfile.mkstemp(dir=directory, prefix=".arena-result-", suffix=".json")
            with os.fdopen(fd, "w", encoding="utf-8") as handle:
                json.dump(payload, handle, ensure_ascii=False)
            os.replace(temp, self.result_path)
            self.send_response(204)
            self.end_headers()
        except Exception as error:  # noqa: BLE001 - report malformed submissions
            self.log_message("result rejected: %s", error)
            self.send_error(400)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True)
    parser.add_argument("--result", required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--token-file", default="")
    args = parser.parse_args()

    Handler.result_path = os.path.abspath(args.result)
    if args.token_file:
        with open(args.token_file, "r", encoding="utf-8") as handle:
            Handler.token = handle.read().strip()
    root = os.path.abspath(args.root)

    def factory(*handler_args, **handler_kwargs):
        return Handler(*handler_args, directory=root, **handler_kwargs)

    server = ThreadingHTTPServer((args.bind, args.port), factory)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
