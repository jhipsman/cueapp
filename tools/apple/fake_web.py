#!/usr/bin/env python3
"""A stand-in Cue server for the iPhone app's screenshots in CI.

It serves the built web app (web/dist) in its demo mode, signed in as Sam.
Demo mode (web/src/demo.ts) answers Watch and Live TV in the page itself;
this answers the rest, and gives the player a short test film.

    cd web && npm run build
    python3 tools/apple/fake_web.py 8899
"""
import json
import mimetypes
import re
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse

ROOT = Path(__file__).resolve().parents[2]
DIST = ROOT / "web" / "dist"
FILM = ROOT / "tools" / "appletv" / "clock.mp4"
ANSWERS = {
    "/api/onboarding/status": {"firstRunNeeded": False, "streamingOnly": True},
    "/api/auth/me": {"id": 1, "username": "Sam", "role": "admin"},
    "/api/modules": {"streamingOnly": True},
    "/api/profiles": {"profiles": [{"id": 1, "name": "Sam", "main": True, "avatar": "teal"}],
                      "active": 1, "liveTV": True, "avatars": [], "icons": [], "max": 8},
    "/api/me/prefs": {"tourSeen": "1"},
}
PLAY = {"url": "/api/film.mp4", "title": "Night Harbor", "release": "Night Harbor 1080p WEB",
        "fileName": "", "sizeBytes": 0, "quality": "1080p", "option": 1, "options": 3}
# The player asks this server for its film; every other page is in demo mode.
DEMO = """<script>if (location.pathname.startsWith('/watch/play/')) localStorage.removeItem('cue-demo')
else localStorage.setItem('cue-demo', '1'); localStorage.setItem('cue-lite', 'off')</script>"""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        path = urlparse(self.path).path
        if path in ANSWERS:
            return self.reply(200, json.dumps(ANSWERS[path]).encode(), "application/json")
        if path.startswith("/api/play/tmdb/"):
            return self.reply(200, json.dumps(PLAY).encode(), "application/json")
        if path == "/api/film.mp4":
            return self.film()
        if path.startswith("/api/"):
            return self.reply(404, b'{"error":"Not in the stand-in server"}', "application/json")
        file = (DIST / path.lstrip("/")).resolve()
        if file.is_file() and file.is_relative_to(DIST):
            return self.reply(200, file.read_bytes(), mimetypes.guess_type(file.name)[0] or "application/octet-stream")
        page = (DIST / "index.html").read_text().replace("<head>", "<head>" + DEMO, 1)
        self.reply(200, page.encode(), "text/html; charset=utf-8")

    do_HEAD = do_GET

    def film(self):
        data = FILM.read_bytes()
        asked = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if not asked:
            return self.reply(200, data, "video/mp4", {"Accept-Ranges": "bytes"})
        start = int(asked[1])
        end = min(int(asked[2] or len(data)), len(data) - 1)
        self.reply(206, data[start:end + 1], "video/mp4",
                   {"Accept-Ranges": "bytes", "Content-Range": f"bytes {start}-{end}/{len(data)}"})

    def reply(self, status, body, kind, more=None):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for name, value in (more or {}).items():
            self.send_header(name, value)
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 8899), Handler).serve_forever()
