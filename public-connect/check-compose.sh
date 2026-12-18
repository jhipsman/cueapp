#!/usr/bin/env bash
# Disposable Linux integration test. Never read a user .env, certificate or origin.
set -euo pipefail
cd "$(dirname "$0")"
browser_check="$PWD/check-browser.cjs"
umask 077
scratch=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/cue-connect.XXXXXXXX")
name="cue-connect-$(openssl rand -hex 6)"
export CONNECT_TLS_DIR="$scratch" CONNECT_TEST_CA="$scratch/fullchain.pem"
export CONNECT_ORIGIN=https://connect.localhost:18443 CONNECT_TEST_LOOPBACK=1
export CONNECT_BIND_IP=127.0.0.1 CONNECT_HTTPS_PORT=18443
compose() { docker compose --env-file /dev/null -p "$name" -f compose.yml "$@"; }
cleanup() {
  compose down --timeout 5 --rmi local || echo "Could not stop temporary project $name" >&2
  rm -rf -- "$scratch"
}
trap cleanup EXIT

# An ephemeral self-signed certificate for the reserved loopback name only.
openssl req -x509 -nodes -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -days 1 \
  -subj /CN=connect.localhost -addext subjectAltName=DNS:connect.localhost \
  -keyout "$scratch/privkey.pem" -out "$CONNECT_TEST_CA"
# Only these two files are mounted in the unprivileged proxy. Their parent
# directory remains private to this test even on rootless Docker.
chmod 0444 "$scratch/privkey.pem" "$CONNECT_TEST_CA"
# Test exactly the staged files, including the proxy config permissions.
bash prepare-staging.sh "$scratch/bundle"
cd "$scratch/bundle"
sha256sum --check --quiet SHA256SUMS

# Render staging offline. The loopback settings above must not leak into it.
CONNECT_HOST_IPV4=192.0.2.10 bash staging.sh config | node -e '
  const assert = require("node:assert/strict")
  const config = JSON.parse(require("node:fs").readFileSync(0, "utf8"))
  const {connect, tls} = config.services
  assert.equal(config.name, "cue-public-connect")
  assert.deepEqual(Object.keys(config.services).sort(), ["connect", "tls"])
  assert.equal(connect.build.context, process.cwd())
  assert.deepEqual(connect.environment, {CONNECT_ORIGIN: "https://connect.cuetv.me"})
  assert.deepEqual(Object.keys(connect.networks), ["private"])
  assert.equal(config.networks.private.internal, true)
  assert.ok(!connect.ports?.length && !connect.volumes?.length)
  assert.equal(tls.ports.length, 1)
  const {host_ip, published, target, protocol} = tls.ports[0]
  assert.deepEqual([host_ip, String(published), target, protocol], ["192.0.2.10", "443", 8443, "tcp"])
  assert.ok(tls.volumes.every(m => m.type === "bind" && m.read_only))
  assert.deepEqual(tls.volumes.map(m => m.source).sort(), [
    process.cwd() + "/nginx.conf", "/etc/cue-connect/tls/fullchain.pem", "/etc/cue-connect/tls/privkey.pem"
  ].sort())
'
for address in "" 0.0.0.0 127.0.0.1 169.254.1.1 224.0.0.1 192.0.2.256 192.0.2.01 192.0.2.1/24 ::1; do
  if CONNECT_HOST_IPV4="$address" bash staging.sh config >/dev/null 2>&1; then
    echo "Staging accepted invalid bind address: $address" >&2
    exit 1
  fi
done

compose config --quiet
compose up --build --detach --wait --wait-timeout 60
compose exec -T tls nginx -t
relay=$(compose ps -q connect)
test "$(docker inspect -f '{{len .HostConfig.PortBindings}}' "$relay")" = 0
test "$(docker inspect -f '{{len .NetworkSettings.Networks}}' "$relay")" = 1
test "$(docker network inspect -f '{{.Internal}}' "${name}_private")" = true
compose exec -T connect node -e '
  const routes = require("node:fs").readFileSync("/proc/net/route", "utf8")
  if (/^\S+\s+00000000\s/m.test(routes)) throw Error("Relay has a default route")
'
probe() {
  curl --silent --show-error --max-time 3 --resolve connect.localhost:18443:127.0.0.1 \
    --noproxy connect.localhost --cacert "$CONNECT_TEST_CA" "$@" "$CONNECT_ORIGIN/" -o /dev/null -w '%{http_code}'
}
test "$(probe --retry 10 --retry-connrefused -H 'X-Forwarded-Proto: http')" = 200
test "$(probe -H 'Host: wrong.invalid')" = 403
test "$(probe -H 'Cookie: synthetic=fixture')" = 403
test "$(probe -H 'Authorization: Bearer fixture')" = 403
node check-https.mjs

if [[ ${1:-} == --browser ]]; then
  # Trust this one generated certificate only in a fresh Chromium profile.
  (
    export HOME="$scratch/browser"
    mkdir -p "$HOME/.pki/nssdb"
    certutil -d "sql:$HOME/.pki/nssdb" --empty-password -N
    certutil -d "sql:$HOME/.pki/nssdb" -A -n cue-loopback -t 'C,,' -i "$CONNECT_TEST_CA"
    node "$browser_check" --compose
  )
fi
