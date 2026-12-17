# Standalone Cue public website

From this directory, run `node check.mjs` with Node 22 or later. Start
with `node server.mjs` and open http://localhost:8787. The preview uses
a synthetic test clip and a short-lived in-memory session. Each transfer
contains a display name and a sample source choice. Use a fictional name.
The demo rejects provider fields. The Android TV app uses the separate
[Cue Connect](../public-connect/README.md) HTTPS service for account setup
by phone. Without that service, the TV's LAN code only opens an offline demo.

The phone link puts the session ID after `/phone#` to keep it out of HTTP
request URLs. Pairing requests send the ID in the JSON body without cookies.
Keep request body logging off. A submitted link cannot send a second setup.
For local testing use **Open phone view here**. A separate phone cannot
reach localhost on the computer.

With Playwright and Chromium installed, run `node check-browser.cjs` for
an optional browser walkthrough on loopback port 18787. Set `CHROMIUM_PATH`
to use an existing Chromium binary. The test exercises keyboard navigation,
phone setup, code reuse rejection and sample playback.

The QR library embedded in preview.html is Kazuhiko Arase's QRCode from
qrcode-terminal (MIT). The sample clip was generated with FFmpeg testsrc2.

For staging, build from this directory only. Set PUBLIC_ORIGIN to the exact
HTTPS staging origin and bind port 8787 to loopback behind a separate
reverse proxy host. Use a single process and rate limit /pair. Sessions
expire after five minutes and disappear on restart. Do not mount household
config or share cookies. Leave the existing domain, private API and TV
downloads on their current origin. No live deployment or DNS edits are
part of this branch.
