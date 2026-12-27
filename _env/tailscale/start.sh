#!/usr/bin/env bash
set -exuo pipefail

# Brings the host onto the tailnet, so that everything which is not the blog or
# the mail server can be published on the tailnet address instead of on the
# internet. See _env/README.md for what is public and what is not.

STATE_DIR="/rw/tailscale"
SOCKET="${STATE_DIR}/tailscaled.sock"

# Where mailcow keeps the certificates it serves; see issue_cert below.
CERT_DIR="/rw/certs_mailcow"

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

# issue_cert: keep a certificate for this node's MagicDNS name in the directory
# mailcow mounts into postfix and dovecot as /etc/ssl/mail.
#
# Submission, imap, pop3 and sieve are on the tailnet now, where clients
# connect to the MagicDNS name. mail.duckpond.ch's certificate does not cover
# it, and dehydrated cannot issue one that does: http-01 validation needs the
# name reachable from the internet, and a .ts.net name never is. Tailscale
# issues it over dns-01 instead.
#
# `tailscale cert` is also the renewal: it reuses what it has until the
# certificate is near expiry, so calling it on a timer is the whole mechanism.
function issue_cert(){
  local domain

  # Asked of the daemon rather than configured, so there is no second copy of
  # the tailnet's name to get wrong. The first DNSName in the status is this
  # node's own -- "Self" precedes "Peer" -- and it comes fully qualified with a
  # trailing dot, which a certificate name must not have.
  domain="${TS_CERT_DOMAIN:-$(
    tailscale --socket="${SOCKET}" status --json \
    | grep -m1 '"DNSName"' \
    | tr -d ' ",' \
    | cut -d: -f2 \
    | sed 's/\.$//'
  )}"

  if [ -z "${domain}" ]; then
    echo "no MagicDNS name for this node; skipping the mail certificate" >&2
    return 0
  fi

  tailscale --socket="${SOCKET}" cert \
    --cert-file "${CERT_DIR}/tailnet-fullchain.pem" \
    --key-file "${CERT_DIR}/tailnet-key.pem" \
    "${domain}"

  # postfix wants one file holding the key and the chain, named by an sni map.
  cat "${CERT_DIR}/tailnet-key.pem" "${CERT_DIR}/tailnet-fullchain.pem" \
    > "${CERT_DIR}/tailnet-sni-chain.pem.new"
  chmod 0600 "${CERT_DIR}/tailnet-sni-chain.pem.new"
  mv "${CERT_DIR}/tailnet-sni-chain.pem.new" "${CERT_DIR}/tailnet-sni-chain.pem"
  printf '%s\t/etc/ssl/mail/tailnet-sni-chain.pem\n' "${domain}" \
    > "${CERT_DIR}/tailnet-sni"

  # dovecot names its certificate in configuration, so the block is generated
  # here and pulled in by mailcow-extra/dovecot-extra.conf.
  cat > "${CERT_DIR}/tailnet-dovecot.conf" <<EOF
local_name ${domain} {
  ssl_cert = </etc/ssl/mail/tailnet-fullchain.pem
  ssl_key = </etc/ssl/mail/tailnet-key.pem
}
EOF

  # Nothing is restarted from here. Dovecot does need telling -- it reads the
  # certificate when it parses its configuration -- but the container that
  # already holds the docker socket for exactly that job is letsencrypt, whose
  # hook watches this file (reload_tailnet_cert in dehydrated/etc/hook.sh).
  # Writing the files is all this container does, so it needs no socket and
  # therefore no root on the host.
}

if [ -d "${CERT_DIR}" ]; then
  (
    while true; do
      issue_cert || echo "issue_cert failed; will try again" >&2
      sleep "${TS_CERT_INTERVAL:-12h}"
    done
  ) &
else
  echo "${CERT_DIR} is not mounted; not managing a mail certificate" >&2
fi

# Exit when tailscaled does, so that `restart: always` restarts the tailnet and
# not just a container with a dead daemon in it.
wait -n
