#!/usr/bin/env bash
set -exuo pipefail

# Brings the host onto the tailnet, so that everything which is not the blog or
# the mail server can be published on the tailnet address instead of on the
# internet. See _env/README.md for what is public and what is not.

STATE_DIR="/rw/tailscale"
SOCKET="${STATE_DIR}/tailscaled.sock"

tailscaled \
  --state="${STATE_DIR}/tailscaled.state" \
  --socket="${SOCKET}" \
  --port="${TS_PORT:-41641}" \
  --tun=tailscale0 \
  &

# `tailscale up` talks to the daemon over that socket, so it has to wait for it
# rather than race it.
dockerize \
  -wait "file://${SOCKET}" \
  -timeout "${DOCKERIZE_TIMEOUT:-60s}" \
  true

# --accept-dns=false matters more here than anywhere else: this shares the
# host's network namespace, so accepting MagicDNS would rewrite the server's
# own /etc/resolv.conf and point it at the tailnet resolver.
#
# TS_AUTHKEY is only needed the first time; afterwards the node is already
# authenticated and the key in the state directory is what identifies it.
tailscale \
  --socket="${SOCKET}" \
  up \
    --hostname="${TS_HOSTNAME:-duckpond}" \
    --accept-dns=false \
    --accept-routes=false \
    ${TS_AUTHKEY:+--authkey="${TS_AUTHKEY}"}

tailscale --socket="${SOCKET}" ip -4

# Exit when tailscaled does, so that `restart: always` restarts the tailnet and
# not just a container with a dead daemon in it.
wait
