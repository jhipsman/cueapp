"""Run only behind an owner-authenticated Cloud preview. Read feed on loopback."""
import argparse
import ipaddress
import json
import re
import time
from http.server import ThreadingHTTPServer
from pathlib import Path
from viewer import Handler, HERE, LOCK, EVENTS, PAGES, ORIGIN

feed = None
updated = 0


def valid(data):
    now = int(time.time())
    if not isinstance(data, dict) or set(data) != {'last', 'rows'}:
        return False
    if type(data['last']) != int or not 0 <= data['last'] <= now + 120:
        return False
    items = data['rows']
    if not isinstance(items, list) or len(items) > 500:
        return False
    for r in items:
        if not isinstance(r, list) or len(r) != 4:
            return False
        i, t, screen, code = r
        if not (type(i) == type(t) == int and 0 < i < 2**31 and now - 1020 < t < now + 120
                and isinstance(screen, str) and screen in PAGES | {'start'}
                and isinstance(code, str) and code in EVENTS | {'repeat'}):
            return False
    return True


class Bridge(Handler):
    def do_GET(self):
        if self.path == '/trace/':
            return self.reply(200, (HERE / 'viewer.html').read_bytes(), 'text/html; charset=utf-8')
        if self.path == '/' and self.server.home:
            return self.reply(200, self.server.home.read_bytes(), 'text/html; charset=utf-8')
        if self.path == '/trace/feed' and ipaddress.ip_address(self.client_address[0]).is_loopback:
            with LOCK:
                return self.reply(200, json.dumps(feed).encode(), 'application/json')
        self.reply(404)

    def do_DELETE(self):
        global feed
        if self.path != '/trace/feed' or self.headers.get('Origin') != self.server.origin:
            return self.reply(403)
        with LOCK:
            feed = None
        self.reply(204)

    def do_POST(self):
        global feed, updated
        if self.path != '/trace/feed' or self.headers.get('Origin') != self.server.origin:
            return self.reply(403)
        n = self.headers.get('Content-Length', '')
        if not re.fullmatch(r'[0-9]{1,5}', n) or int(n) > 40960 or self.headers.get('Content-Type') != 'application/json':
            return self.reply(400)
        try:
            data = json.loads(self.rfile.read(int(n)))
        except (ValueError, RecursionError):
            return self.reply(400)
        if not valid(data):
            return self.reply(400)
        with LOCK:
            updated = time.monotonic()
            feed = data
        self.reply(204)


class Preview(ThreadingHTTPServer):
    def service_actions(self):
        global feed
        with LOCK:
            if time.monotonic() - updated > 900:
                feed = None


if __name__ == '__main__':
    args = argparse.ArgumentParser()
    args.add_argument('origin')
    args.add_argument('--home', type=Path)
    opts = args.parse_args()
    if not ORIGIN.fullmatch(opts.origin):
        args.error('Use the owner-only preview origin')
    with Preview(('0.0.0.0', 3000), Bridge) as server:
        server.origin = opts.origin
        server.home = opts.home
        server.serve_forever()
