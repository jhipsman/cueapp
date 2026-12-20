"""Ephemeral Apple TV test receiver. The LAN listener has no read endpoint."""
import argparse
import base64
import hashlib
import hmac
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import threading
import time
import webbrowser
from collections import deque
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HERE = Path(__file__).resolve().parent
CONFIG = HERE.parent / 'CueTV' / 'Local.xcconfig'
EVENTS = set("""up down left right select menu focus rail content pick enter search home movies
shows live sports browse profile push back askFocus askOpen settingsEnter playing stalled failed
wideFocus posterFocus posterPressed titleOpen titleReady titleError playFocus listFocus infoFocus channelFocus playAction listAction infoAction channelAction posterOverlap posterClipped ignoredPoster
playerAction playerScrub playerMenu playerOverlap
gap beat paused searchOverlap settingsOverlap ignoredSelect bannerOverlap liveOverlap titleOverlap askOverlap narrow blocked""".split())
PAGES = set("search home movies shows live sports browse profile".split())
ORIGIN = re.compile(r'https://[a-z0-9-]+--preview\.chatgpt\.site')
LOCK = threading.Lock()
SHARE = secrets.token_urlsafe(18)
KEY = secrets.token_hex(32)
seen = {}
rows = deque(maxlen=500)
last = 0
serial = 0
page = 'start'
recent = deque(maxlen=8)


def receive(body, signature):
    global last, serial, page
    expected = base64.b64encode(hmac.digest(KEY.encode(), body, hashlib.sha256))
    if not hmac.compare_digest(signature.encode(), expected):
        return False
    parts = body.decode('ascii', 'replace').split()
    now = int(time.time())
    if not (3 <= len(parts) <= 82 and re.fullmatch('[0-9]{10}', parts[0])
            and abs(now - int(parts[0])) <= 45 and re.fullmatch('[a-fA-F0-9-]{36}', parts[1])
            and set(parts[2:]) <= EVENTS):
        return False
    with LOCK:
        for uid in [k for k, t in seen.items() if now - t > 95]:
            del seen[uid]
        if parts[1] in seen or len(seen) >= 1500:
            return False
        seen[parts[1]] = now
        while rows and now - rows[0][1] >= 900:
            rows.popleft()
        if now - last > 10:
            recent.clear()
            page = 'start'
        last = now
        for code in parts[2:]:
            if code == 'beat':
                continue
            if code in PAGES:
                page = code
            if code in ('focus', 'push', 'back', 'enter', 'rail', 'content', 'askOpen', 'settingsEnter',
                        'paused', 'playAction', 'listAction', 'infoAction', 'channelAction', 'titleOpen',
                        'playerAction', 'playerScrub', 'playerMenu') or code.endswith('Focus'):
                recent.clear()
            repeat = False
            if code in ('up', 'down', 'left', 'right', 'select'):
                # One alert per burst. Count a new burst after an action,
                # direction change or pause, even if the control keeps focus.
                if recent and (recent[-1][1] != code or now - recent[-1][0] > 4):
                    recent.clear()
                recent.append((now, code))
                if len(recent) == 3 and now - recent[0][0] > 4:
                    recent.popleft()
                repeat = len(recent) == 3
            for event in ([code, 'repeat'] if repeat else [code]):
                serial += 1
                rows.append([serial, now, page, event])
    return True


def snapshot():
    with LOCK:
        return {'last': last, 'rows': [r for r in rows if time.time() - r[1] < 900]}


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(3)

    def log_message(self, *args):
        pass

    def reply(self, status, body=b'', mime='text/plain', cors=False):
        self.send_response(status)
        self.send_header('Content-Type', mime)
        self.send_header('Content-Length', str(len(body)))
        self.send_header('Cache-Control', 'no-store')
        self.send_header('X-Frame-Options', 'DENY')
        self.send_header('Referrer-Policy', 'no-referrer')
        if cors:
            self.send_header('Access-Control-Allow-Origin', self.headers['Origin'])
            self.send_header('Access-Control-Allow-Methods', 'GET')
            self.send_header('Access-Control-Allow-Headers', 'Authorization')
            self.send_header('Access-Control-Allow-Private-Network', 'true')
        self.end_headers()
        self.wfile.write(body)


class Ingest(Handler):
    def do_POST(self):
        length = self.headers.get('Content-Length', '')
        if self.path != '/events' or not re.fullmatch('[0-9]{1,4}', length) or int(length) > 2048:
            return self.reply(400)
        self.reply(204 if receive(self.rfile.read(int(length)), self.headers.get('X-Cue-MAC', '')) else 403)


class LocalServer(ThreadingHTTPServer):
    def service_actions(self):
        with LOCK:
            while rows and time.time() - rows[0][1] >= 900:
                rows.popleft()


class Local(Handler):
    def local(self):
        return self.headers.get('Host') == '127.0.0.1:8798'

    def bridge(self):
        return self.local() and self.path == '/stream' and ORIGIN.fullmatch(self.headers.get('Origin', ''))

    def do_OPTIONS(self):
        if self.bridge():
            return self.reply(204, cors=True)
        self.reply(403)

    def do_GET(self):
        if self.bridge():
            if not secrets.compare_digest(self.headers.get('Authorization', '').encode(), ('Bearer ' + SHARE).encode()):
                return self.reply(403, cors=True)
            return self.reply(200, json.dumps(snapshot()).encode(), 'application/json', True)
        if not self.local() or self.headers.get('Origin', 'http://127.0.0.1:8798') != 'http://127.0.0.1:8798':
            return self.reply(403)
        if self.path == '/':
            html = (HERE / 'viewer.html').read_text().replace('LOCAL_CODE', SHARE)
            return self.reply(200, html.encode(), 'text/html; charset=utf-8')
        if self.path == '/events':
            return self.reply(200, json.dumps(snapshot()).encode(), 'application/json')
        self.reply(404)


def address():
    try:
        interface = re.search(r'interface: (\w+)', subprocess.check_output(
            ['route', '-n', 'get', 'default'], text=True)).group(1)
        return subprocess.check_output(['ipconfig', 'getifaddr', interface], text=True).strip()
    except (OSError, AttributeError, subprocess.CalledProcessError):
        return ''


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--ip', help='Mac Wi-Fi or Ethernet IPv4 address')
    args = parser.parse_args()
    host = args.ip or address()
    if not host or not any(ipaddress.IPv4Address(host) in ipaddress.ip_network(n)
                           for n in ['10.0.0.0/8', '192.168.0.0/16', '172.16.0.0/12']):
        parser.error('Use --ip followed by your Mac’s private network IPv4 address.')
    os.umask(0o077)
    if CONFIG.exists():
        match = re.search(r'^CUE_TRACE_KEY = ([a-f0-9]{64})$', CONFIG.read_text(), re.M)
        if not match:
            parser.error('Existing Local.xcconfig is not a viewer configuration.')
        KEY = match[1]
    with ThreadingHTTPServer((host, 8799), Ingest) as lan, LocalServer(('127.0.0.1', 8798), Local) as local:
        CONFIG.write_text(f'CUE_TRACE_HOST = {host}\nCUE_TRACE_KEY = {KEY}\n')
        threading.Thread(target=lan.serve_forever, daemon=True).start()
        print('Cue viewer on http://127.0.0.1:8798/ • Apple TV receiver on', host, '• Control-C to stop')
        webbrowser.open('http://127.0.0.1:8798/')
        try:
            local.serve_forever()
        except KeyboardInterrupt:
            lan.shutdown()
