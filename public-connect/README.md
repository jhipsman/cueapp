# Cue Connect

Cue Public TV can use this standalone phone page and one-use relay for setup.
An unconfigured TV build offers only the offline demo over its local QR link.
Manual setup on the TV remains available. Use synthetic data and controlled
test devices during development.

## Run locally

From the repository root, use Node 22 or later. The relay has no package dependencies.

```sh
node public-connect/check.mjs
CONNECT_ORIGIN=http://127.0.0.1:8788 HOST=127.0.0.1 PORT=8788 node public-connect/server.mjs
```

The HTTP exception is for loopback tests only. Opening the root page without
a QR fragment prompts for a new code. The check uses ephemeral loopback ports,
synthetic encrypted messages and a simulated proxy. It checks origin handling,
the static file allowlist, body limits, concurrent submissions and reads,
cancellation, expiry, replay and capacity.

With Playwright and Chromium installed, run `node public-connect/check-browser.cjs`
for a phone walkthrough on loopback port 18788. Set `CHROMIUM_PATH` to select
an existing Chromium executable.

## Configure a private test environment

Use a dedicated HTTPS origin that you control. Replace the placeholder
`https://connect.example.org` in both commands. Run the service and TV build
from the repository root in separate shells.

```sh
CONNECT_ORIGIN=https://connect.example.org HOST=127.0.0.1 PORT=8788 node public-connect/server.mjs
bash android/gradlew -p public-tv -PcueConnectOrigin=https://connect.example.org assembleDebug
```

- Set the exact canonical origin with no trailing slash, path, credentials,
  query or fragment. The server fails to start without `CONNECT_ORIGIN`.
- Terminate TLS at a trusted, isolated reverse proxy with a valid certificate.
  Accept only the configured host over HTTPS. Preserve `Host` and `Origin`
  and overwrite `X-Forwarded-Proto` with `https`. Keep the Node port private.
  Anyone who can modify the served JavaScript can read setup data before
  encryption. Protect the proxy, build and static files accordingly.
- Keep this origin, cookie scope, project, network, certificates and routes
  separate from Household and the public website demo. The relay rejects
  cookies and authorization headers. Disable proxy logs, request recording,
  caching, automatic retries and third-party scripts. Deny outbound network
  access for the relay. Add per-client rate limits at the proxy.
- Run one process. If packaging with Docker, use only `public-connect/` as
  the build context. The image runs as the node user on port 8788. Use a
  private container network with the proxy and no persistent volumes.

The optional Compose project publishes only to host loopback for a dedicated
host TLS proxy. Validate its settings without starting any service using

```sh
CONNECT_ORIGIN=https://connect.example.org docker compose --env-file /dev/null -f public-connect/compose.yml config --quiet
```

Keep this project separate. Never combine its file with a household Compose
file or reuse a household environment file. Validate proxy reachability and
egress isolation on staging before use.

Before using the flow on a TV, verify certificate and host checks, the proxy
headers, cache and logging settings, and the actual destinations on your test
network. Use a fresh QR for every retry. Verify that leaving setup invalidates
the session, an expired code fails and a second phone cannot overwrite an
accepted submission. The loopback checks do not exercise a real TLS proxy or TV.

## Transfer protocol

The TV creates independent random 256-bit read and write secrets and a separate
AES-256 key. Only the write secret and encryption key go in the QR fragment
after `/#`. Never record or share that link. Compare the phone and TV codes
before entering setup details. The phone sends a fresh 12-byte IV, ciphertext
and 16-byte AES-GCM tag as one lowercase hex string of 58–24,000 characters.
The TV authenticates and decrypts it. The relay stores only opaque envelopes,
secret hashes and session state in memory.

GET serves only `/`, `/phone.js` and `/phone.css`. Each API call uses POST
with `Content-Type: application/json`. Send exactly the fields listed below.
The secrets are 64 lowercase hex characters each. The phone must send a matching
`Origin` header. TV requests may omit it. All other origins are rejected.

| Path | Fields | Success |
| --- | --- | --- |
| `/v1/open` | `read`, `write` | 201 with an empty body |
| `/v1/send` | `write`, `envelope` | 204 once |
| `/v1/take` | `read` | 204 pending, then 200 with raw hex as `text/plain` once |
| `/v1/cancel` | `read` | 204 after discarding any pending envelope |

Sessions expire five minutes after opening, even during polling. Taking or
cancelling clears the envelope and reserves both hashes until expiry. A
restart clears all sessions. Unknown, spent or expired secrets return 410.
Duplicate opens return 409. The service caps bodies at 24,256 bytes for send
and 256 bytes otherwise. The 512-session cap includes reserved hashes.
Process-wide budgets per ten seconds allow 32 opens, 128 sends, 4,096 takes
and 512 cancellations. Hitting either limit returns 429.
