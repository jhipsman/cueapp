#!/usr/bin/env python3
"""A stand-in Cue server for the Apple TV app's screenshots in CI.

It answers what each screen asks for with made-up titles shaped like the
real server's answers (as android/app/src/sharedTest/.../FakeCue.kt does
for the Fire TV / Google TV walk-through), and draws each poster as a soft
gradient of its own colour. Anything else gets a 404, and is logged.

    python3 tools/appletv/fake_cue.py 8899
"""
import colorsys
import json
import struct
import sys
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8899
BASE = f"http://127.0.0.1:{PORT}"
NAMES = ["Night Harbor", "Paper Moons", "Signal Fire", "Glass Rivers", "Northbound", "Copper Sky",
         "Quiet Hours", "Last Light", "Marigold", "Orbit", "Dispatch", "The Valley"]
STORY = "A story told over one long summer in a small coastal town."


def card(i, kind=None):
    kind = kind or ("tv" if i % 3 == 0 else "movie")
    n = i % len(NAMES)
    return {"kind": kind, "tmdbId": 100 + i, "title": NAMES[n], "year": 2014 + i % 10,
            "overview": STORY, "rating": 7.4,
            "posterUrl": f"{BASE}/art/poster/{n}.png", "backdropUrl": f"{BASE}/art/backdrop/{n}.png"}


def cards(count, start=0, kind=None):
    return [card(start + i, kind) for i in range(count)]


def home():
    cont = card(1, "tv") | {"season": 2, "episode": 4, "episodeTitle": "Low Tide", "progress": 0.4}
    new = card(6, "tv") | {"season": 1, "episode": 3, "episodeTitle": "Lanterns", "new": True}
    return {"hero": card(0, "movie") | {"logoUrl": ""},
            "rows": [{"key": "continue", "title": "Continue Watching", "items": [cont, card(2, "movie") | {"progress": 0.7}]},
                     {"key": "new-episodes", "title": "New Episodes", "items": [new]},
                     {"key": "trending-movies", "title": "Trending Movies", "items": cards(10, 2, "movie")},
                     {"key": "trending-tv", "title": "Trending Shows", "items": cards(10, 4, "tv")}]}


def title(kind, tmdb):
    t = card(tmdb - 100, kind) | {
        "logoUrl": "", "genres": ["Drama"], "runtime": 112, "tagline": "Some tides bring things back.",
        "certification": "TV-14", "more": cards(8, 3), "thumb": "up", "inList": True,
        "directors": ["Ana Reyes"],
        "people": [{"id": 500 + i, "name": n, "character": c} for i, (n, c) in enumerate(
            [("Ana Reyes", "Captain Rhee"), ("Tom Hale", "Jonah"), ("Mira Osei", "Dr. Lane"), ("Sam Ortiz", "The Keeper")])]}
    if kind == "tv":
        t |= {"seasons": [{"number": 1, "name": "Season 1", "episodes": 6}, {"number": 2, "name": "Season 2", "episodes": 6}],
              "resumeSeason": 2, "resumeEpisode": 4}
    return t


def episodes(season):
    return [{"season": season, "episode": e, "title": f"Episode {e}", "overview": STORY, "runtime": 48,
             "stillUrl": f"{BASE}/art/backdrop/{(e + season) % len(NAMES)}.png", "aired": True,
             "progress": 0.5 if (season, e) == (2, 4) else None, "finished": season == 1 or e < 4}
            for e in range(1, 7)]


def browse():
    return {"services": [{"key": "netflix", "name": "Netflix"}, {"key": "prime", "name": "Prime Video"}, {"key": "max", "name": "Max"}],
            "collections": [{"key": "acclaimed", "title": "Critically acclaimed", "blurb": "The best-rated films and shows."},
                            {"key": "family", "title": "Family movie night", "blurb": "Rated G or PG, and well liked."}],
            "franchises": [{"id": 10, "name": "Star Wars"}]}


def coming():
    out = cards(8, 5, "movie")
    for i, c in enumerate(out):
        c |= {"soon": True, "outDate": f"2027-01-{i * 3 + 2:02d}" if i != 3 else ""}
    return out


def png(kind, i):
    w, h = (300, 450) if kind == "poster" else (640, 360)
    hue = (i * 47 % 360) / 360
    deep = colorsys.hsv_to_rgb(hue, 0.55, 0.32)
    bright = colorsys.hsv_to_rgb((hue + 30 / 360) % 1, 0.45, 0.78)
    rows = []
    for y in range(h):
        row = bytearray([0])
        for x in range(w):
            t = (x / w + (h - y) / h) / 2
            row += bytes(int(255 * (deep[k] + (bright[k] - deep[k]) * t)) for k in range(3))
        rows.append(bytes(row))
    raw = zlib.compress(b"".join(rows), 6)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", raw) + chunk(b"IEND", b"")


ART = {}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, kind="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def answer(self):
        u = urlparse(self.path)
        p, q = u.path, parse_qs(u.query)
        m = self.command
        parts = p.strip("/").split("/")
        if p.startswith("/art/"):
            kind, n = parts[1], int(parts[2].removesuffix(".png"))
            key = (kind, n)
            if key not in ART:
                ART[key] = png(kind, n)
            return self.send(200, ART[key], "image/png")
        if p == "/api/auth/me":
            return self.send(200, {"username": "sam", "role": "admin"})
        if p == "/api/watch/home":
            return self.send(200, home())
        if p.startswith("/api/watch/logo/"):
            return self.send(200, {"url": ""})
        if p.startswith("/api/watch/extras/"):
            return self.send(200, {"colour": "60, 90, 140"})
        if len(parts) == 6 and parts[:3] == ["api", "watch", "tv"] and parts[4] == "season":
            return self.send(200, episodes(int(parts[5])))
        if len(parts) == 4 and parts[:2] == ["api", "watch"] and parts[2] in ("movie", "tv") and parts[3].isdigit():
            return self.send(200, title(parts[2], int(parts[3])))
        if p == "/api/watch/browse":
            return self.send(200, browse())
        if p == "/api/watch/top":
            kind = q.get("kind", ["all"])[0]
            name = {"movie": "Top 10 movies", "tv": "Top 10 shows"}.get(kind, "Top 10 today")
            return self.send(200, {"title": name, "items": cards(10, 1, None if kind == "all" else kind),
                                   "services": [], "genres": [], "countries": {"US": "United States"}})
        if p == "/api/watch/coming-soon":
            return self.send(200, coming())
        if p == "/api/watch/ask" and m == "GET":
            return self.send(200, {"ready": True})
        if p == "/api/watch/ask":
            return self.send(200, {"reply": "Here are a few easy laughs for tonight, all under two hours.",
                                   "heading": "Funny, under two hours", "cards": cards(8, 1)})
        if p == "/api/live/channels":
            return self.send(200, {"configured": False})
        if m in ("PUT", "DELETE") and p.startswith("/api/watch/"):
            return self.send(200, {})
        print("not in the stand-in:", m, p, flush=True)
        return self.send(404, {"error": "Not in the stand-in server."})

    do_GET = do_PUT = do_POST = do_DELETE = answer


if __name__ == "__main__":
    print(f"stand-in Cue on {BASE}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
