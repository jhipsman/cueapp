import base64
import hashlib
import hmac
from pathlib import Path
import re
import sys
import time
import unittest
import uuid

ROOT = Path(__file__).resolve().parents[2] / 'appletv'
sys.path.insert(0, str(ROOT / 'Viewer'))
import bridge
import viewer


class ReceiverTests(unittest.TestCase):
    def setUp(self):
        viewer.rows.clear()
        viewer.recent.clear()
        viewer.last = 0

    def signed(self, events, offset=0):
        msg = f'{int(time.time()) + offset} {uuid.uuid4()} {events}'.encode()
        return msg, base64.b64encode(hmac.digest(viewer.KEY.encode(), msg, hashlib.sha256)).decode()

    def test_allowlist_matches_app(self):
        enum = (ROOT / 'CueTV/Diagnostics.swift').read_text().split('enum CueEvent: String {')[1].split('}')[0]
        self.assertEqual(set(re.findall('[A-Za-z]+', enum)) - {'case'}, viewer.EVENTS)

    def test_privacy(self):
        message, signature = self.signed('select')
        self.assertFalse(viewer.receive(message, ''))
        self.assertFalse(viewer.receive(message + b' up', signature))
        self.assertFalse(viewer.receive(*self.signed('select', -60)))
        self.assertFalse(viewer.receive(*self.signed('select private-title')))
        self.assertTrue(viewer.receive(message, signature))
        self.assertFalse(viewer.receive(message, signature))
        snap = viewer.snapshot()
        self.assertTrue(bridge.valid(snap))
        self.assertFalse(bridge.valid(dict(snap, title='private')))
        self.assertFalse(bridge.valid(dict(snap, rows=[[1, int(time.time()), 'home', 'secret']])))

    def test_focus_and_bound(self):
        for events in ['home down focus down focus down', 'search askFocus select push askOpen', 'focus select select select']:
            self.assertTrue(viewer.receive(*self.signed(events)))
        self.assertEqual([r[3] for r in viewer.rows].count('repeat'), 1)
        self.assertEqual(viewer.rows[-1][2], 'search')
        for _ in range(8):
            self.assertTrue(viewer.receive(*self.signed('focus ' * 80)))
        self.assertEqual(len(viewer.rows), 500)

    def test_one_warning_per_unanswered_burst(self):
        for events in ['shows wideFocus select posterPressed select select select select',
                       'right focus posterFocus select push titleOpen titleReady back',
                       'home focus down focus posterFocus select select select',
                       'left playerScrub left playerScrub left playerScrub select playerMenu',
                       'playFocus select playAction select playAction select playAction']:
            self.assertTrue(viewer.receive(*self.signed(events)))
        self.assertEqual([r[2] for r in viewer.rows if r[3] == 'repeat'], ['shows', 'home'])
        self.assertTrue(bridge.valid(viewer.snapshot()))

    def test_preview_origin(self):
        self.assertTrue(viewer.ORIGIN.fullmatch("https://test--3000--preview.chatgpt.site"))
        self.assertFalse(viewer.ORIGIN.fullmatch("https://test--3000--preview.chatgpt.site.example.org"))
