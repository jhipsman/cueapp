#!/usr/bin/env bash
# Assemble an isolated context locally. Never start containers or contact a host.
set -euo pipefail
umask 077
target=${1:?Supply a new directory for the Connect bundle}
mkdir -- "$target"
target=$(realpath -- "$target")
cd "$(dirname "$0")"

files=(.dockerignore Dockerfile compose.yml nginx.conf server.mjs index.html phone.css phone.js check-https.mjs staging.sh)
for file in "${files[@]}"; do
  if [[ ! -f $file || -L $file ]]; then
    echo "Expected a regular Connect file: $file" >&2
    exit 1
  fi
  install -m 0600 -- "$file" "$target/$file"
done
cd "$target"
# The bind-mounted config must be readable by Nginx (101:101).
chmod 0644 nginx.conf
sha256sum -- "${files[@]}" > SHA256SUMS
