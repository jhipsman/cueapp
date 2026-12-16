# Standalone Cue public website

Run node check.mjs with Node 22 or later. Start with node server.mjs and
open http://localhost:8787. The preview uses a synthetic test clip and
a short-lived in-memory session. It does not accept playlist credentials.
The QR library embedded in preview.html is Kazuhiko Arase's QRCode from
qrcode-terminal (MIT). The sample clip was generated with FFmpeg testsrc2.

For staging, build from this directory only. Set PUBLIC_ORIGIN to the exact
HTTPS staging origin and bind port 8787 to loopback behind a separate
reverse proxy host. Use a single process and rate limit /pair. Sessions
expire after five minutes and disappear on restart. Do not mount household
config or share cookies. Leave the existing domain, private API and TV
downloads on their current origin. No live deployment or DNS edits are
part of this branch.
