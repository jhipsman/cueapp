"""Exercise the Apple TV screenshot server over loopback HTTP."""
import json
import struct
import threading
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from urllib.request import Request, urlopen

if __package__:
    from . import fake_cue
else:
    import fake_cue


class ScreenshotServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        server = fake_cue.make_server(0)
        cls.server = server
        cls.addClassCleanup(server.server_close)
        cls.base = f"http://127.0.0.1:{server.server_port}"
        base = patch.object(fake_cue, "BASE", cls.base)
        base.start()
        cls.addClassCleanup(base.stop)
        worker = threading.Thread(target=server.serve_forever, args=(0.05,))
        worker.start()
        cls.addClassCleanup(worker.join)
        cls.addClassCleanup(server.shutdown)

    def get(self, path, profile="shots"):
        req = Request(self.base + path, headers={"X-Cue-Profile": profile})
        return urlopen(req, timeout=5)

    def get_json(self, path):
        with self.get(path) as response:
            self.assertEqual(response.headers.get_content_type(), "application/json")
            return json.load(response)

    def test_active_profile(self):
        result = self.get_json("/api/profiles")
        self.assertEqual(result["active"], 1)
        self.assertIs(result["liveTV"], True)
        sam, = result["profiles"]
        self.assertEqual(sam["id"], result["active"])
        self.assertEqual(sam["name"], "Sam")
        self.assertEqual(sam["avatar"], "teal")
        self.assertIs(sam["hasPin"], False)
        self.assertEqual(sam["theme"]["accent"], "#2DD4BF")

    def test_home_stream_delivers_each_preview_before_the_next(self):
        legacy = self.get_json("/api/watch/home")
        self.assertEqual(self.get_json("/api/watch/home?progressive=0"), legacy)
        self.assertNotIn("partial", legacy)
        # Hold the server at each delay until the client reads a full line.
        # This catches buffering without depending on machine speed.
        gate = threading.Barrier(2, timeout=5)
        with patch.object(fake_cue, "sleep", side_effect=lambda delay: gate.wait()):
            with self.get("/api/watch/home?progressive=1") as response:
                self.assertEqual(response.headers.get_content_type(), "application/x-ndjson")
                self.assertEqual(response.headers["X-Accel-Buffering"], "no")
                early = json.loads(response.readline())
                gate.wait()
                leading = json.loads(response.readline())
                gate.wait()
                final = json.loads(response.readline())
                self.assertEqual(response.read(), b"")

        rows = {row["key"]: row for row in legacy["rows"]}
        self.assertEqual(early, {"partial": True, "rows": [rows["continue"]]})
        self.assertIs(leading["partial"], True)
        resume, movies = leading["rows"]
        self.assertEqual(resume, rows["continue"])
        self.assertEqual(movies["key"], "trending-movies")
        self.assertEqual(movies["items"], rows["trending-movies"]["items"][:6])
        self.assertEqual(leading["hero"], final["hero"])
        self.assertEqual(final, legacy)

    def test_title_rows_match_their_detail_pages(self):
        with self.get("/api/watch/home", "shelf-shots") as response:
            rows = json.load(response)["rows"]
        movies = [r for r in rows if r["items"][0]["kind"] == "movie"]
        self.assertEqual([len(r["items"]) for r in movies], [20, 1, 8, 2, 14, 1, 4])
        for row in movies:
            movie = row["items"][-1]
            with self.get(f"/api/watch/movie/{movie['tmdbId']}", "shelf-shots") as response:
                self.assertEqual(json.load(response)["title"], movie["title"])

    def test_refresh_while_title_is_open(self):
        with self.get("/api/watch/home?progressive=1", "refresh-shelves") as response:
            first, leading = json.loads(response.readline()), json.loads(response.readline())
            self.assertEqual(first["rows"][0]["key"], "continue")
            self.assertNotIn("out-now", [row["key"] for row in leading["rows"]])
            with self.get("/api/watch/movie/102", "refresh-shelves") as detail:
                self.assertEqual(json.load(detail)["title"], "Signal Fire")
            final = json.loads(response.readline())
            release, resume = final["rows"][:2]
            self.assertEqual(release["key"], "out-now")
            self.assertEqual(resume, first["rows"][0])
            self.assertEqual(release["items"][0]["tmdbId"], resume["items"][1]["tmdbId"])

    def test_slow_hero_keeps_resume_available(self):
        with self.get("/api/watch/home?progressive=1", "late-hero") as stream:
            first = json.loads(stream.readline())
            self.assertNotIn("hero", first)
            movie = first["rows"][0]["items"][1]
            self.assertEqual(movie["title"], "Signal Fire")
            gate = self.server.resume_gates["late-hero"]
            self.get("/api/watch/movie/102", "refresh-shelves").close()
            self.assertFalse(gate.is_set())
            self.get("/api/watch/movie/102", "late-hero").close()
            self.assertTrue(gate.is_set())
            leading, complete = json.loads(stream.readline()), json.loads(stream.readline())
            self.assertEqual(leading["hero"], complete["hero"])
            self.assertEqual(first["rows"][0], complete["rows"][0])

    def test_menu_fixtures_are_isolated(self):
        with self.assertRaises(HTTPError) as error:
            self.get("/api/watch/browse", "retry-menu")
        self.assertEqual(error.exception.code, 503)
        with self.get("/api/watch/browse", "retry-menu") as retry:
            self.assertEqual(json.load(retry), fake_cue.browse())
        with patch.object(fake_cue, "sleep") as paused:
            self.get("/api/watch/browse", "slow-menu").close()
            paused.assert_called_once_with(4)
            self.get("/api/watch/browse").close()
            paused.assert_called_once_with(4)
        hold = self.base + "/fixture/hold-browse"
        urlopen(Request(hold, method="PUT"), timeout=5).close()
        gate = self.server.browse_gate
        with patch.object(gate, "wait", return_value=True) as waiting:
            self.get("/api/watch/browse").close()
            waiting.assert_not_called()
            self.get("/api/watch/browse", "slow-menu").close()
            waiting.assert_called_once_with(45)
        urlopen(Request(hold, method="DELETE"), timeout=5).close()
        self.assertTrue(gate.is_set())
        self.assertIsNone(self.server.browse_gate)

    def test_browse_service_and_film_series(self):
        for service in self.get_json("/api/watch/browse")["services"]:
            page = self.get_json(f"/api/watch/browse/service/{service['key']}")
            self.assertEqual(page["name"], service["name"])
            self.assertEqual([len(row["items"]) for row in page["rows"]], [10, 4, 12, 5, 10, 4])
            self.assertEqual(len({row["key"] for row in page["rows"]}), 6)
        grid = self.get_json("/api/watch/browse/franchise/10")["items"]
        self.assertEqual(len(grid), 14)
        for item in [page["rows"][0]["items"][2], page["rows"][-1]["items"][0], grid[12]]:
            with self.get(f"/api/watch/movie/{item['tmdbId']}", "shelf-shots") as response:
                self.assertEqual(item["title"], json.load(response)["title"])

    def test_resume_title_and_artwork(self):
        episode = self.get_json("/api/watch/home")["rows"][0]["items"][0]
        path = f"/api/watch/tv/{episode['tmdbId']}"
        self.assertEqual(self.get_json(path)["title"], episode["title"])
        for actor in self.get_json(path)["people"]:
            person = self.get_json(f"/api/watch/person/{actor['id']}")
            self.assertEqual(person["name"], actor["name"])
        season = self.get_json(f"{path}/season/{episode['season']}")
        self.assertIn(episode["episode"], [item["episode"] for item in season])
        for field, size in (("posterUrl", (300, 450)), ("backdropUrl", (640, 360))):
            url = episode[field]
            self.assertTrue(url.startswith(self.base + "/art/"))
            with urlopen(url, timeout=5) as response:
                self.assertEqual(response.headers.get_content_type(), "image/png")
                png = response.read()
                self.assertTrue(png.startswith(b"\x89PNG\r\n\x1a\n"))
                self.assertEqual(struct.unpack(">II", png[16:24]), size)

    def test_player_fixture(self):
        answer = self.get_json("/api/play/tmdb/tv/101/2/4?option=1&client=web")
        self.assertEqual(answer["options"], 2)
        with urlopen(Request(answer["url"], headers={"Range": "bytes=0-7"}), timeout=5) as response:
            self.assertEqual(response.status, 206)
            self.assertEqual(response.read()[4:], b"ftyp")
        with urlopen(Request(answer["url"], method="HEAD"), timeout=5) as response:
            self.assertEqual(response.headers["Accept-Ranges"], "bytes")
            self.assertGreater(int(response.headers["Content-Length"]), 1000)
        self.assertEqual(self.get_json("/api/watch/tv/101/next?season=2&episode=4")["episode"], 5)
        self.assertEqual(self.get_json("/api/watch/skips/tv/101")["intro"]["end"], 35)

    def test_retry_is_isolated(self):
        path = "/api/play/tmdb/movie/100?option=1&client=web"
        request = Request(self.base + path, headers={"X-Cue-Profile": "retry-shots"})
        with self.assertRaises(HTTPError) as failed:
            urlopen(request, timeout=5)
        self.assertEqual(failed.exception.code, 503)
        failed.exception.close()
        self.assertEqual(self.get_json(path)["url"], self.base + "/clock.mp4")
        with urlopen(request, timeout=5) as response:
            self.assertEqual(json.load(response)["url"], self.base + "/clock.mp4")
        self.assertEqual(self.get_json("/api/live/play/c1")["url"], "/clock.mp4")

    def test_channel_outage_only_affects_the_requested_channel_and_profile(self):
        path = "/api/live/play/c2"
        headers = {"X-Cue-Profile": "guide-shots"}
        with self.assertRaises(HTTPError) as failed:
            urlopen(Request(self.base + path, headers=headers), timeout=5)
        with failed.exception as response:
            self.assertEqual(response.code, 503)
            self.assertEqual(json.load(response)["error"], "Fixture channel unavailable")
        self.assertEqual(self.get_json(path)["url"], "/clock.mp4")
        with urlopen(Request(self.base + "/api/live/play/c0", headers=headers), timeout=5) as response:
            self.assertEqual(json.load(response)["url"], "/clock.mp4")

    def test_remove_release_reminder(self):
        def update(method):
            req = Request(self.base + "/api/watch/remind/movie/102", method=method,
                          headers={"X-Cue-Profile": "shots"})
            with urlopen(req, timeout=5) as response:
                self.assertEqual(json.load(response)["reminding"], method == "PUT")

        self.addCleanup(update, "PUT")
        before = self.get_json("/api/watch/movie/102")
        self.assertTrue(before["reminding"])
        self.assertTrue(any(row["key"] == "out-now" for row in self.get_json("/api/watch/home")["rows"]))
        update("DELETE")
        self.assertEqual(self.get_json("/api/watch/movie/102"), before | {"reminding": False})
        self.assertFalse(any(row["key"] == "out-now" for row in self.get_json("/api/watch/home")["rows"]))

    def test_live_guide_and_sports(self):
        channels = self.get_json("/api/live/channels")["channels"]
        game = self.get_json("/api/live/sports")["big"]
        channel = game["channel"]["id"]
        self.assertIn(channel, [entry["id"] for entry in channels])
        guide = self.get_json("/api/live/guide?ids=" + channel)
        self.assertIn(game["channel"]["now"]["title"],
                      [show["title"] for show in guide["programmes"][channel]])


if __name__ == "__main__":
    unittest.main()
