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

## Test the complete HTTPS stack

On Linux with Docker Engine 25+, Compose 2.20.2+, OpenSSL and Node 22+, run
`bash public-connect/check-compose.sh`. Add `--browser` for the Chromium walkthrough
with Playwright and `certutil` (Ubuntu package `libnss3-tools`). Set
`CHROMIUM_PATH` to the installed executable. Port 18443 on loopback must be free.

This creates a disposable project with the real Nginx proxy and Node relay. It
generates a one-day certificate for `connect.localhost`, verifies the network
boundary, exercises encrypted delivery and cancellation over HTTPS, then removes
the project and certificate. The optional browser check trusts the certificate
in a temporary profile only. No external accounts, phone or TV are used.

## Prepare connect.cuetv.me locally

From the repository root on Linux, run the following with a new destination
outside the checkout. The script copies the current working files, including
local edits. Review them first. It needs Bash and GNU coreutils.

```sh
bash public-connect/prepare-staging.sh ../cue-connect-staging
cd ../cue-connect-staging
sha256sum --check SHA256SUMS
CONNECT_HOST_IPV4=192.0.2.10 docker compose --env-file staging.env -p cue-public-connect -f compose.yml config
```

The example address is for configuration review only. In a clean shell with
no inherited Connect settings, expect only the proxy to publish TCP 443,
the relay on the internal network, and the build context inside the bundle.
The bundle contains no certificate, key or provider data. The Compose test
builds this same file selection with synthetic loopback settings.

Before any infrastructure changes, obtain explicit owner approval. Verify
the DigitalOcean team, project and dedicated Droplet, including its IPv4
address and attached firewalls. Allow SSH only from admin addresses and
HTTPS only from approved test addresses. Check existing A, AAAA, CNAME and
wildcard answers before adding the single Connect record. Stop on any
conflict or shared destination. Check that no parent-domain cookies will
be sent to Connect. Leave the apex, www and Household records alone.

After approval, transfer only the bundle to a fresh private directory on
the dedicated host. Verify the manifest against the trusted local copy and
run `sha256sum --check SHA256SUMS`. Keep `nginx.conf` readable by UID 101
(mode 0644 inside the private directory). Never apply that mode to a real
private key. Follow the staging steps below. For step 2, replace the sample
exports with these commands in a clean Bash shell, setting CONNECT_HOST_IPV4
to the verified interface address first.

```sh
set -a
source ./staging.env
set +a
export COMPOSE_PROJECT_NAME=cue-public-connect
```

Confirm the origin is `https://connect.cuetv.me` and the bind address is
the dedicated IP before starting. If acceptance fails, stop the isolated
project with the command below and keep the TV build unconfigured.

## Stage on a dedicated DigitalOcean host

Use a separate hostname, cookie scope, TLS certificate, firewall and Compose
project. Keep the Household host, volumes, DNS, keys, cookies and environments
out of this setup. Copy only `public-connect/` to the staging host. Run the
following commands **from that directory**. Do not use the repository root
Compose file. Protect write access to the phone client, proxy and image. Code
running on the phone can read credentials before encryption.

1. Point the approved staging hostname to the dedicated host and obtain a
   publicly trusted certificate for that exact name. Place its full chain
   and private key outside the checkout as `fullchain.pem` and `privkey.pem`.
   The proxy runs as UID and GID 101. Give it read access to those two files
   only, accounting for user namespace mapping. Keep the private key inaccessible
   to other users. The relay has no certificate mount.
2. Set the exact, canonical HTTPS origin without a path, trailing slash, login,
   query or fragment. Replace the sample host and certificate directory below.
   The proxy binds to `127.0.0.1:8443` by default. For an approved dedicated
   host set `CONNECT_BIND_IP` to its own interface address and
   `CONNECT_HTTPS_PORT` to 443. Restrict inbound traffic to the test devices
   with the host's network firewall. For a nonstandard port, include it in
   `CONNECT_ORIGIN`. Never open relay port 8788.

```sh
export CONNECT_ORIGIN=https://connect.example.org
export CONNECT_TLS_DIR=/etc/cue-connect/tls
export CONNECT_BIND_IP=192.0.2.10
export CONNECT_HTTPS_PORT=443
docker compose --env-file /dev/null -f compose.yml config --quiet
docker compose --env-file /dev/null -f compose.yml up --build --detach --wait
docker compose --env-file /dev/null -f compose.yml ps
```

3. From a trusted test machine with Node 22+, set the same `CONNECT_ORIGIN`
   and run `node check-https.mjs`. The check verifies the TLS chain and
   hostname, all three assets, response headers, origin enforcement, single-use
   delivery, replay rejection and cancellation. It never follows redirects.
   Also check the firewall and destinations from the test network. Confirm
   no routes, requests or cookies are shared with Household.
4. Only after the check passes, build the TV client in the development
   checkout from its repository root. Use
   `CUE_CONNECT_ORIGIN="$CONNECT_ORIGIN" bash android/gradlew -p public-tv assembleDebug`.
   The optional GitHub variable `CUE_CONNECT_ORIGIN` is for an approved origin
   accessible to CI. CI checks that origin before packaging. Leave it unset
   for a private host restricted to test devices.
5. Use synthetic logins first. Compare the code on both screens, confirm on TV
   and test expiration, Back, backgrounding, discard, replay and account removal.
   Verify the actual TV reaches only the expected services before testing an
   authorized provider account.

The relay has one replica and no published ports, persistent volumes or
default internet route. Nginx terminates TLS, rate-limits clients, forwards
the original authority, overwrites the forwarded protocol and disables request
logs, retries and caching. The relay rejects cookies and authorization headers.
A restart drops pending sessions. After certificate renewal, recreate the proxy
with `docker compose --env-file /dev/null -f compose.yml up --detach --force-recreate --no-deps tls`
and rerun the HTTPS check. To stop the isolated project use
`docker compose --env-file /dev/null -f compose.yml down` in the same directory.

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
