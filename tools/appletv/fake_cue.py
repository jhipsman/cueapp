#!/usr/bin/env python3
"""A stand-in Cue server for the Apple TV app's screenshots in CI.

It answers what each screen asks for with made-up titles shaped like the
real server's answers (as android/app/src/sharedTest/.../FakeCue.kt does
for the Fire TV / Google TV walk-through), and draws each poster as a soft
gradient of its own colour. Anything else gets a 404, and is logged.

    python3 tools/appletv/fake_cue.py 8899
"""
import colorsys
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import re
import struct
import sys
import zlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Event
from time import sleep
from urllib.parse import urlparse, parse_qs

PORT = int(sys.argv[1]) if __name__ == "__main__" and len(sys.argv) > 1 else 8899
BASE = f"http://127.0.0.1:{PORT}"
NAMES = ["Night Harbor", "Paper Moons", "Signal Fire", "Glass Rivers", "Northbound", "Copper Sky",
         "Quiet Hours", "Last Light", "Marigold", "Orbit", "Dispatch", "The Valley"]
STORY = "A story told over one long summer in a small coastal town."
CAST = [("Ana Reyes", "Captain Rhee"), ("Tom Hale", "Jonah"), ("Mira Osei", "Dr. Lane"), ("Sam Ortiz", "The Keeper")]


def card(i, kind=None):
    kind = kind or ("tv" if i % 3 == 0 else "movie")
    n = i % len(NAMES)
    return {"kind": kind, "tmdbId": 100 + i, "title": NAMES[n], "year": 2014 + i % 10,
            "overview": STORY, "rating": 7.4,
            "posterUrl": f"{BASE}/art/poster/{n}.png", "backdropUrl": f"{BASE}/art/backdrop/{n}.png"}


def cards(count, start=0, kind=None):
    return [card(start + i, kind) for i in range(count)]


def shelf_card(i):
    # Unique titles let the remote tests check which details page opened,
    # including beyond the first screenful of a horizontally scrolling row.
    return card(100 + i, "movie") | {"title": f"Reel {i:02d}"}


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
        "people": [{"id": 500 + i, "name": n, "character": c} for i, (n, c) in enumerate(CAST)]}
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
    # Every row is a shifted slice of the same gradient. Build that strip
    # once so drawing a shelf of posters doesn't hold up the Home stream.
    strip = bytes(int(255 * (deep[k] + (bright[k] - deep[k]) * x / (2 * w)))
                  for x in range(2 * w) for k in range(3))
    rows = []
    for y in range(h):
        offset = 3 * round(w * (h - y) / h)
        row = strip[offset:offset + 3 * w]
        if kind == "backdrop":
            # Someone standing with their head near the top edge, as in many
            # real backdrops: a header drawn over it shows in the screenshots.
            half = (max(0, 34 ** 2 - (y - 50) ** 2) ** 0.5 if y < 84 else 14 if y < 100 else min(80, 40 + (y - 100) * 2))
            half = round(half)
            row = row[:3 * (w // 2 - half)] + bytes((24, 24, 32)) * (2 * half) + row[3 * (w // 2 + half):]
        rows.append(b"\0" + row)
    raw = zlib.compress(b"".join(rows), 6)

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", raw) + chunk(b"IEND", b"")


def iso(hours):
    return (datetime.now(timezone.utc) + timedelta(hours=hours)).replace(microsecond=0).isoformat().replace("+00:00", "Z")


CHANNELS = [("News 24", "news", "Evening Report"), ("World News", "news", "The World Tonight"),
            ("Sports One", "sports", "NFL Football: Bills at Chiefs"), ("Sports Two", "sports", "College Basketball"),
            ("Cartoon Club", "kids", "Saturday Toons"), ("Cinema One", "movies", "Night Harbor"), ("Arts Channel", "general", "Gallery Hour")]


def channel(i):
    name, cat, show = CHANNELS[i]
    return {"id": f"c{i}", "num": i + 1, "name": name, "category": cat, "favorite": i in (0, 2),
            "logo": f"/api/live/logo/c{i}",
            "now": {"title": show, "desc": "Tonight's top stories, with the weather and sport.", "start": iso(-0.5), "stop": iso(0.5)}}


def channels():
    return {"configured": True,
            "categories": [{"id": "news", "name": "News"}, {"id": "sports", "name": "Sports"}, {"id": "kids", "name": "Kids"},
                           {"id": "movies", "name": "Movies"}, {"id": "general", "name": "General"}],
            "channels": [channel(i) for i in range(len(CHANNELS))]}


def guide(ids):
    out = {}
    for n, cid in enumerate(i for i in ids if i):
        i = int(cid[1:]) if cid[1:].isdigit() and int(cid[1:]) < len(CHANNELS) else 0
        long = n % 2
        out[cid] = [{"title": "Earlier Edition", "start": iso(-1.5), "stop": iso(-0.5)},
                    {"title": CHANNELS[i][2], "desc": "Tonight's top stories, with the weather and sport.", "start": iso(-0.5), "stop": iso(0.5 + long * 0.5)},
                    {"title": "The Week Ahead" if long else "Late Night Live", "start": iso(0.5 + long * 0.5), "stop": iso(2)},
                    {"title": "Overnight", "start": iso(2), "stop": iso(4)}]
    return {"programmes": out}


def team(name, short, abbr, score, color):
    return {"id": abbr, "name": name, "short": short, "abbr": abbr, "score": score, "record": "9-2", "color": color}


def sports():
    big = {"id": "1", "league": "nfl", "leagueName": "NFL", "state": "in", "detail": "Q3 4:12", "start": iso(-1.5),
           "title": "Bills at Chiefs", "onNow": True, "home": team("Kansas City Chiefs", "Chiefs", "KC", "17", "e31837"),
           "away": team("Buffalo Bills", "Bills", "BUF", "21", "00338d"), "networks": ["CBS"], "channel": channel(2)}
    soon = [{"id": str(10 + k), "league": "nba", "leagueName": "NBA", "state": "pre", "detail": "", "start": iso(2 + k),
             "title": t, "onNow": False, "home": team(h, h.split()[-1], h[:3].upper(), "", c1), "away": team(a, a.split()[-1], a[:3].upper(), "", c2),
             "networks": ["ESPN"]}
            for k, (t, h, a, c1, c2) in enumerate([("Lakers at Celtics", "Boston Celtics", "Los Angeles Lakers", "007a33", "552583"),
                                                   ("Heat at Knicks", "New York Knicks", "Miami Heat", "006bb6", "98002e"),
                                                   ("Suns at Nuggets", "Denver Nuggets", "Phoenix Suns", "0e2240", "1d1160")])]
    return {"source": "espn", "big": big, "now": [big], "soon": soon, "teams": []}


def person(pid):
    name = CAST[pid - 500][0] if 500 <= pid < 500 + len(CAST) else "Guest"
    return {"id": pid, "name": name, "knownFor": "Acting", "born": "1981-04-02", "birthplace": "Seville, Spain",
            "biography": f"{name} is an actor known for quiet, watchful parts in coastal dramas, and for a long run on stage before the first film.",
            "credits": cards(12, 2)}


def service(key, name):
    return {"key": key, "name": name, "logo": ""}


SERVICES = [service("netflix", "Netflix"), service("prime", "Prime Video"), service("disney", "Disney+"), service("max", "Max"),
            service("hulu", "Hulu"), service("peacock", "Peacock")]


def phone_home():
    # Every kind of row and card the iPhone app's Home draws.
    data = home()
    data["rows"][0]["items"][1] |= {"finishNudge": "30 min left"}
    data["rows"][2]["items"][1] |= {"top10": True}
    data["rows"][2]["items"][2] |= {"inTheaters": True}
    data["rows"].insert(1, {"key": "my-list", "title": "My List", "items": cards(7, 3)})
    data["top10"] = [s | {"items": cards(10, i), "movies": cards(10, i, "movie"), "shows": cards(10, i + 3, "tv")} for i, s in enumerate(SERVICES)]
    return data


def phone(m, p, q):
    """What only the iPhone app asks for, or draws more of (profile "phone")."""
    parts = p.strip("/").split("/")
    if m == "GET" and p == "/api/watch/home":
        return phone_home()
    if m == "GET" and p == "/api/profiles":
        people = [("Sam", "teal"), ("Ana", "purple/fox"), ("Kids", "orange/panda")]
        return {"profiles": [{"id": i + 1, "name": n, "avatar": a, "hasPin": i == 1, "main": i == 0, "theme": {"accent": "#e4e4e7"}}
                             for i, (n, a) in enumerate(people)],
                "active": 1, "liveTV": True, "max": 6,
                "avatars": ["grey", "teal", "red", "blue", "purple", "orange", "green", "pink", "yellow"],
                "icons": ["fox", "cat", "dog", "panda", "koala", "lion", "frog", "unicorn", "rocket", "star"]}
    if p == "/api/watch/this-week":
        day = datetime.now().date()
        return [card(3 * i, "tv") | {"season": 2, "episode": 5 + i, "episodeTitle": "Low Tide", "airDate": str(day + timedelta(days=i))} for i in range(5)]
    if p == "/api/watch/browse":
        films = ["Star Wars", "Harbor Saga", "The Orbit Films", "Lantern Tales"]
        return browse() | {"services": SERVICES, "franchises": [{"id": 10 + i, "name": n, "poster": f"{BASE}/art/poster/{i}.png"} for i, n in enumerate(films)]}
    if p.startswith("/api/watch/browse/collection/"):
        return {"items": cards(24, 1)}
    if p == "/api/watch/top":
        kind = q.get("kind", ["all"])[0]
        return {"title": "Top 10 today", "items": cards(10, 1, None if kind == "all" else kind), "services": SERVICES,
                "genres": ["Action", "Comedy", "Drama"], "countries": {"US": "United States", "GB": "United Kingdom"}}
    if p == "/api/watch/collections" and m == "GET":
        return [{"id": 1, "name": "Rainy Sundays", "onHome": True, "pinned": False, "count": 9, "items": cards(9, 2)}]
    if p.startswith("/api/watch/person/") and p.endswith("/in-cue"):
        return {"keys": ["movie-102", "tv-103"]}
    if p.startswith("/api/watch/person/"):
        roles = [c | {"episodeTitle": "Captain Rhee"} for c in cards(12, 2)]
        return person(int(parts[3])) | {"photo": f"{BASE}/art/poster/4.png", "roles": roles}
    if p == "/api/watch/year":
        top = [{"kind": "tv", "tmdbId": 100 + 3 * i, "title": card(3 * i)["title"], "hours": 31.5 - 5 * i, "episodes": 40 - 6 * i,
                "backdropUrl": card(3 * i)["backdropUrl"]} for i in range(5)]
        return {"year": 2026, "hours": 212.4, "titles": 64, "shows": 21, "movies": 43, "episodes": 180, "days": 141, "top": top,
                "topMovie": {"kind": "movie", "tmdbId": 101, "title": "Paper Moons", "hours": 4.1, "backdropUrl": card(1)["backdropUrl"]},
                "busiestDay": "2026-02-14", "busiestDayHours": 7.5, "busiestMonth": "February", "first": "Night Harbor"}
    if p == "/api/reports" and m == "GET":
        base = {"who": "Ana", "avatar": "purple/fox", "kind": "tv", "tmdbId": 103, "season": 2, "episode": 4, "title": "Glass Rivers",
                "createdAt": iso(-20), "updatedAt": iso(-20)}
        return {"owner": True, "open": 1, "reports": [
            base | {"id": 1, "problem": "sound", "status": "open", "note": "Voices are out of step", "release": "Glass.Rivers.S02E04.1080p"},
            base | {"id": 2, "problem": "subtitles", "status": "fixed", "reply": "Found better ones."}]}
    if p == "/api/live/channels":
        extra = {"countries": [{"code": "US", "name": "United States"}], "homeCountry": "US",
                 "topics": [{"key": k, "name": k.title()} for k in ("news", "sports", "kids", "movies")], "languages": [{"name": "English"}], "lists": []}
        data = channels()
        for c in data["channels"]:
            c |= {"country": "US", "language": "English", "topic": c["category"], "rank": c["num"]}
        return data | extra
    if p in ("/api/live/reminders", "/api/live/follows"):
        return []
    if p == "/api/live/search":
        return {"hits": [{"channel": channel(5), "show": channel(5)["now"], "onNow": True}]}
    if p.startswith("/api/live/sports/teams"):
        return {"mine": [], "leagues": [{"key": "nfl", "name": "NFL"}, {"key": "nba", "name": "NBA"}],
                "teams": [team("Kansas City Chiefs", "Chiefs", "KC", "", "e31837"), team("Buffalo Bills", "Bills", "BUF", "", "00338d")]}
    if p == "/api/me/prefs":
        return {"autoplayNext": "1"}
    if p == "/api/profile/streaming":
        return {"quality": "4k", "size": "smart", "remux": "avoid", "hdr": "prefer", "dolbyVision": "allow", "efficient": True, "lightSound": True, "services": ["netflix"]}
    return None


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

    def sample(self):
        # Local 90-second H.264 timer with an English mov_text track.
        data = Path(__file__).with_name("clock.mp4").read_bytes()
        start, end, status = 0, len(data) - 1, 200
        requested = self.headers.get("Range")
        if requested:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", requested)
            if not match:
                return self.send(416, {})
            start, status = int(match[1]), 206
            if match[2]:
                end = min(end, int(match[2]))
            if start > end:
                return self.send(416, {})
        self.send_response(status)
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if status == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(data[start:end+1])

    def reminded(self):
        return self.headers.get("X-Cue-Profile") == "shots" and getattr(self.server, "reminding", True)

    def catalog(self):
        data = home()
        profile = self.headers.get("X-Cue-Profile")
        if profile == "shelf-shots":
            data["rows"][2]["items"] = [shelf_card(i) for i in range(1, 21)]
            for row, length in enumerate([1, 8, 2, 14, 1, 4], start=1):
                data["rows"].append({"key": f"strip-{row}", "title": f"Collection {row}",
                                     "items": [shelf_card(row * 20 + i) for i in range(1, length + 1)]})
        if profile == "refresh-shelves":
            # The real server puts Out now above Continue Watching. Both
            # rows carry the same movie but only one carries its progress.
            data["rows"].insert(0, {"key": "out-now", "title": "Out now", "items": [card(2, "movie")]})
        if self.reminded():
            data["rows"].append({"key": "out-now", "title": "Out now", "items": [card(2, "movie")]})
        return data

    def stream_home(self):
        print("progressive Home", flush=True)
        complete = self.catalog()
        rows = {row["key"]: row for row in complete["rows"]}
        resume = rows["continue"]
        movies = rows["trending-movies"]
        # Like loadWatchHome, send a six-card prefix and keep the banner
        # stable when the other shelves arrive.
        early = {"partial": True, "rows": [resume]}
        leading = {"partial": True, "hero": complete["hero"],
                   "rows": [resume, movies | {"items": movies["items"][:6]}]}
        profile = self.headers.get("X-Cue-Profile")
        gate = None
        if profile in ("refresh-shelves", "late-hero"):
            gate = Event()
            self.server.resume_gates[profile] = gate
        self.send_response(200)
        self.send_header("Content-Type", "application/x-ndjson")
        self.send_header("X-Accel-Buffering", "no")
        self.end_headers()
        try:
            for frame in (early, leading, complete):
                self.wfile.write(json.dumps(frame).encode() + b"\n")
                self.wfile.flush()
                if gate and frame is (early if profile == "late-hero" else leading):
                    gate.wait(25)
                if frame.get("partial"):
                    sleep(0.15)
        except (BrokenPipeError, ConnectionResetError):
            pass  # Leaving Home cancels the stream.
        finally:
            if gate and self.server.resume_gates.get(profile) is gate:
                self.server.resume_gates.pop(profile, None)

    def answer(self):
        u = urlparse(self.path)
        p, q = u.path, parse_qs(u.query)
        m = self.command
        parts = p.strip("/").split("/")
        if self.headers.get("X-Cue-Profile") == "phone":
            found = phone(m, p, q)
            if found is not None:
                return self.send(200, found)
        if p == "/api/version":
            return self.send(200, {"version": "0.1.500"})
        if p == "/fixture/hold-browse" and m in ("PUT", "DELETE"):
            # The simulator can be slower than a fixed delay. Only the
            # slow-menu fixture waits, and only until the test releases it.
            previous = self.server.browse_gate
            self.server.browse_gate = Event() if m == "PUT" else None
            if previous:
                previous.set()
            return self.send(200, {})
        if p == "/clock.mp4":
            return self.sample()
        if p.startswith("/api/play/tmdb/"):
            if q.get("prefetch"):
                # A title page or the player looking ahead: the real server
                # answers 204 and keeps the answer. Never part of the outage.
                return self.send(204, b"")
            if self.headers.get("X-Cue-Profile") == "retry-shots":
                # A failed request followed by a successful retry, without
                # changing the behavior of the other simulator profiles.
                self.server.fail_once = not getattr(self.server, "fail_once", False)
                if self.server.fail_once:
                    return self.send(503, {"error": "Fixture stream unavailable"})
            return self.send(200, {"url": BASE + "/clock.mp4", "option": int(q.get("option", ["1"])[0]), "options": 2})
        if p.startswith("/api/watch/progress/") and m == "GET":
            return self.send(200, {"position": 0, "duration": 90, "finished": False})
        if p.startswith("/api/watch/skips/"):
            return self.send(200, {"intro": {"start": 20, "end": 35}, "creditsStart": 65})
        if len(parts) == 5 and parts[:3] == ["api", "watch", "tv"] and parts[4] == "next":
            season, episode = int(q["season"][0]), int(q["episode"][0])
            if 0 < episode < 6:
                return self.send(200, episodes(season)[episode])
            return self.send(404, {"error": "End of series"})
        if p == "/api/watch/remind/movie/102" and m in ("PUT", "DELETE"):
            if self.headers.get("X-Cue-Profile") != "shots":
                return self.send(403, {})
            self.server.reminding = m == "PUT"
            return self.send(200, {"reminding": self.server.reminding})
        if p.startswith("/art/"):
            kind, n = parts[1], int(parts[2].removesuffix(".png"))
            key = (kind, n)
            if key not in ART:
                ART[key] = png(kind, n)
            return self.send(200, ART[key], "image/png")
        if p == "/api/auth/me":
            return self.send(200, {"username": "sam", "role": "admin"})
        if p == "/api/profiles" and m == "GET":
            profile = {"id": 1, "name": "Sam", "avatar": "teal", "hasPin": False, "main": True,
                       "theme": {"accent": "#2DD4BF"}}
            return self.send(200, {"profiles": [profile], "active": 1, "liveTV": True})
        if p == "/api/watch/home":
            if m == "GET" and q.get("progressive", [""])[0] == "1":
                return self.stream_home()
            return self.send(200, self.catalog())
        if p.startswith("/api/watch/logo/"):
            return self.send(200, {"url": ""})
        if p.startswith("/api/watch/extras/"):
            return self.send(200, {"colour": "60, 90, 140"})
        if len(parts) == 6 and parts[:3] == ["api", "watch", "tv"] and parts[4] == "season":
            return self.send(200, episodes(int(parts[5])))
        if len(parts) == 4 and parts[:2] == ["api", "watch"] and parts[2] in ("movie", "tv") and parts[3].isdigit():
            if p == "/api/watch/movie/100":
                print("featured title loaded", flush=True)
            result = title(parts[2], int(parts[3]))
            if self.headers.get("X-Cue-Profile") == "shelf-shots" and int(parts[3]) >= 201:
                result["title"] = shelf_card(int(parts[3]) - 200)["title"]
            if p == "/api/watch/movie/102":
                gate = self.server.resume_gates.get(self.headers.get("X-Cue-Profile"))
                if gate:
                    gate.set()
                result["reminding"] = self.reminded()
            return self.send(200, result)
        if p == "/api/watch/browse":
            if self.headers.get("X-Cue-Profile") == "slow-menu":
                # The remote can move away or cancel before Browse arrives.
                gate = self.server.browse_gate
                if gate:
                    gate.wait(45)
                else:
                    sleep(4)
            if self.headers.get("X-Cue-Profile") == "retry-menu":
                self.server.fail_browse = not getattr(self.server, "fail_browse", False)
                if self.server.fail_browse:
                    return self.send(503, {"error": "Fixture collections unavailable"})
            return self.send(200, browse())
        if p.startswith("/api/watch/browse/service/"):
            service = next((s for s in browse()["services"] if s["key"] == parts[-1]), None)
            if not service:
                return self.send(404, {"error": "Unknown service"})
            rows = [{"key": f"provider-{n}", "title": f"Collection {n + 1}",
                     "items": [shelf_card(20 * n + i) for i in range(1, count + 1)]}
                    for n, count in enumerate([10, 4, 12, 5, 10, 4])]
            return self.send(200, service | {"rows": rows})
        if p == "/api/watch/browse/franchise/10":
            return self.send(200, {"items": [shelf_card(i) for i in range(131, 145)]})
        if p == "/api/watch/top":
            kind = q.get("kind", ["all"])[0]
            name = {"movie": "Top 10 movies", "tv": "Top 10 shows"}.get(kind, "Top 10 today")
            return self.send(200, {"title": name, "items": cards(10, 1, None if kind == "all" else kind),
                                   "services": [], "genres": [], "countries": {"US": "United States"}})
        if p == "/api/watch/search":
            term = q.get("q", [""])[0].strip()
            if not term:
                return self.send(200, {"query": "", "sections": [
                    {"key": "recommended", "title": "Recommended for You", "items": cards(12, 3)}]})
            return self.send(200, {"query": term, "sections": [
                {"key": "titles", "title": "Titles", "items": cards(4, 7)},
                {"key": "related", "title": f"More like {card(7)['title']}", "items": cards(8, 12)}]})
        if p == "/api/watch/genre":
            return self.send(200, cards(12, 2, q.get("kind", ["movie"])[0]))
        if p == "/api/watch/coming-soon":
            return self.send(200, coming())
        if p == "/api/watch/ask" and m == "GET":
            return self.send(200, {"ready": True})
        if p == "/api/watch/ask":
            return self.send(200, {"reply": "Here are a few easy laughs for tonight, all under two hours.",
                                   "heading": "Funny, under two hours", "cards": cards(8, 1)})
        if p == "/api/live/channels":
            return self.send(200, channels())
        if p.startswith("/api/live/play/"):
            if p == "/api/live/play/c2" and self.headers.get("X-Cue-Profile") == "guide-shots":
                return self.send(503, {"error": "Fixture channel unavailable"})
            return self.send(200, {"id": parts[-1], "name": "Fixture Live", "url": "/clock.mp4"})
        if p.startswith("/api/live/logo/"):
            key = ("poster", 20 + int(parts[3][1:]))
            if key not in ART:
                ART[key] = png("poster", key[1])
            return self.send(200, ART[key], "image/png")
        if p == "/api/live/guide":
            return self.send(200, guide(q.get("ids", [""])[0].split(",")))
        if p == "/api/live/sports":
            return self.send(200, sports())
        if p.startswith("/api/watch/person/"):
            return self.send(200, person(int(parts[3])))
        if m in ("PUT", "DELETE") and p.startswith("/api/watch/"):
            return self.send(200, {})
        print("not in the stand-in:", m, p, flush=True)
        return self.send(404, {"error": "Not in the stand-in server."})

    do_HEAD = do_GET = do_PUT = do_POST = do_DELETE = answer


def make_server(port):
    server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
    server.resume_gates = {}
    server.browse_gate = None
    return server


if __name__ == "__main__":
    print(f"stand-in Cue on {BASE}", flush=True)
    make_server(PORT).serve_forever()
