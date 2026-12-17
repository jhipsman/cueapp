"""Exercise the Apple TV screenshot server over loopback HTTP."""
import json
import struct
import threading
import unittest
from http.server import ThreadingHTTPServer
from unittest.mock import patch
from urllib.request import Request, urlopen

if __package__:
    from . import fake_cue
else:
    import fake_cue


class ScreenshotServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        server = ThreadingHTTPServer(("127.0.0.1", 0), fake_cue.Handler)
        cls.addClassCleanup(server.server_close)
        cls.base = f"http://127.0.0.1:{server.server_port}"
        base = patch.object(fake_cue, "BASE", cls.base)
        base.start()
        cls.addClassCleanup(base.stop)
        worker = threading.Thread(target=server.serve_forever, args=(0.05,))
        worker.start()
        cls.addClassCleanup(worker.join)
        cls.addClassCleanup(server.shutdown)

    def get(self, path):
        req = Request(self.base + path, headers={"X-Cue-Profile": "shots"})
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

    def test_resume_title_and_artwork(self):
        episode = self.get_json("/api/watch/home")["rows"][0]["items"][0]
        path = f"/api/watch/tv/{episode['tmdbId']}"
        self.assertEqual(self.get_json(path)["title"], episode["title"])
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
