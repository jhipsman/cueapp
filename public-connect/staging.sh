#!/usr/bin/env bash
# Run only from the verified Connect bundle on a dedicated Linux host.
set -euo pipefail
cd "$(dirname "$0")"

[[ $# == 1 ]] || { echo "Expected one staging action" >&2; exit 2; }
case "$1" in
  config) action=(config --format json) ;;
  up) action=(up --build --detach --wait) ;;
  renew) action=(up --detach --force-recreate --no-deps tls) ;;
  ps|down) action=("$1") ;;
  *) echo 'Usage: bash staging.sh config|up|renew|ps|down' >&2; exit 2 ;;
esac

address=${CONNECT_HOST_IPV4:?Set the dedicated staging interface address}
octet='(0|[1-9][0-9]?|1[0-9]{2}|2[0-4][0-9]|25[0-5])'
if [[ ! $address =~ ^$octet(\.$octet){3}$ || $address == 0.* || $address == 127.* ||
      $address == 169.254.* || ${address%%.*} -ge 224 ]]; then
  echo 'Expected a single non-loopback unicast IPv4 address' >&2
  exit 2
fi

# Keep config review offline and permit shutdown even after the IP is removed.
if [[ $1 == up || $1 == renew ]]; then
  if ! ip -o -4 address show up scope global |
    awk -v ip="$address" '{split($4, a, "/"); if (a[1] == ip) found=1} END {exit !found}'; then
    echo 'The staging IPv4 must belong to an active interface on this host' >&2
    exit 2
  fi
fi

# The interface check applies to the local daemon only.
unset DOCKER_HOST DOCKER_CONTEXT
export CONNECT_ORIGIN=https://connect.cuetv.me CONNECT_TLS_DIR=/etc/cue-connect/tls
export CONNECT_BIND_IP="$address" CONNECT_HTTPS_PORT=443
exec docker --context default compose --env-file /dev/null -p cue-public-connect -f compose.yml "${action[@]}"
