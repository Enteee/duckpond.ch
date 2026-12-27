#!/usr/bin/env bash
set -euo pipefail

PWD="$(pwd)"
DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" >/dev/null 2>&1 && pwd )"

DOCKER_COMPOSE="${DIR}/docker-compose.sh"

function usage(){
cat <<EOF
up.sh env [docker-compose-arguments]: run the blog

Options:
  -h|--help               print this help
  -v|--verbose            make verbose
  -ec|--encrypt password  encrypt all .pgp files
  -dc|--decrypt password  decrypt all .pgp files

Environments:
  prod    production environment
  bprod   blog production environment
  mprod   mail production environment
  dev     devlopment envrionment
  noop    do not start an environment

Notes:
  - "up" is the default for docker-compose-arguments

Examples:
  - Clean start production environment:
    ./up.sh -v --decrypt PASSWORD prod up --build --force-recreate

  - Run jekyll only:
    ./up.sh prod up jekyll nginx-https

  - Build jekyll:
    ./up.sh prod build jekyll

  - Backup restore:
    1.  In .env change VOLUME_SYNC_MOUNT to rw
    2.  ./up.sh dev up syncthing
    3.  docker exec -ti duckpondch-syncthing-1 ./start.sh
    4.  Go to syncthing web ui: https://127.0.0.1:8384
    5.  Connect to sync network
    6.  Wait for full sync
    7.  Stop syncthing
    8.  ./up.sh -v dev up volume-sync
    9.  docker exec -ti duckpondch-volume-sync-1 ./restore.sh [backup-to-restore]
    10. In .env change VOLUME_SYNC_MOUNT to ro
EOF
}

#
# encrypt out pw
function encrypt(){
  local out="${1}" && shift
  local pw="${1}" && shift
  local in
  in="$(basename --suffix ".gpg" "${out}")"

  if [ ! -f "${in}" ]; then
    return
  fi

  ( set +x; echo "${pw}" ) \
  | gpg \
    --batch \
    --yes \
    --symmetric \
    --passphrase-fd 0 \
    --output "${out}"\
    "${in}"
}
export -f encrypt

#
# decrypt in pw
function decrypt(){
  local in="${1}" && shift
  local pw="${1}" && shift
  local out
  out="$(basename --suffix ".gpg" "${in}")"

  if [ ! -f "${in}" ]; then
    return
  fi

  ( set +x; echo "${pw}" ) \
  | gpg \
    --decrypt \
    --batch \
    --yes \
    --passphrase-fd 0 \
    --output "${out}"\
    "${in}"
}
export -f decrypt

#
# check_private_bindings NAME...: refuse to start if one of the bind addresses
# that keeps a service off the internet is missing or a wildcard.
#
# An unset value does not fail closed. docker renders `${TAILSCALE_BIND}:8080`
# with nothing in front of the colon as "every address", so a .env that predates
# these settings -- a stale .env.gpg on a freshly installed server, say --
# publishes the draft site, syncthing and the mailcow ui to the internet rather
# than making them unreachable. docker-compose-prod.yml defaults to 127.0.0.1
# for its own publishes, but mailcow's compose file is a submodule and defaults
# ${HTTPS_BIND} to empty, so the check has to live out here.
function check_private_bindings(){
  local env_file="${DIR}/.env"
  local name value

  if [ ! -f "${env_file}" ]; then
    echo "No ${env_file}: decrypt it first (./up.sh --decrypt PASSWORD noop)" >&2
    exit 1
  fi

  for name in "${@}"; do
    value="$(sed -n -E "s/^${name}=\"?([^\"#[:space:]]*)\"?.*/\1/p" "${env_file}" | tail -1)"
    case "${value}" in
      ''|'0.0.0.0'|'*'|'::'|'[::]')
        cat >&2 <<EOF
${name} is "${value}" in ${env_file}.

That publishes the private services -- the draft site, syncthing and the mailcow
ui -- on every address, which is the one thing this setup exists to avoid. Set
it to this host's tailnet address; _env/README.md has the steps.
EOF
        exit 1
      ;;
    esac
  done
}

# check_private_hostport NAME...: the same, for the settings that carry an
# address *and* a port rather than an address alone.
#
# mailcow's mail ports are written IP:PORT ("100.64.0.1:993"), and a bare port
# ("993") means every address. So the failure this catches is not a typo'd
# address but a missing one -- a .env from before these services moved to the
# tailnet, which would put imap, pop3, sieve and submission back on the
# internet without changing anything visible.
function check_private_hostport(){
  local env_file="${DIR}/.env"
  local name value host

  if [ ! -f "${env_file}" ]; then
    echo "No ${env_file}: decrypt it first (./up.sh --decrypt PASSWORD noop)" >&2
    exit 1
  fi

  for name in "${@}"; do
    value="$(sed -n -E "s/^${name}=\"?([^\"#[:space:]]*)\"?.*/\1/p" "${env_file}" | tail -1)"
    host="${value%:*}"
    if [ "${host}" = "${value}" ] || [ -z "${host}" ] ||
      [ "${host}" = "0.0.0.0" ] || [ "${host}" = "*" ]; then
      cat >&2 <<EOF
${name} is "${value}" in ${env_file}, which publishes it on every address.

It needs to be ADDRESS:PORT on this host's tailnet address, like
"100.64.0.1:${value##*:}". Only SMTP_PORT belongs on the internet; see
_env/README.md.
EOF
      exit 1
    fi
  done
}

env_noop(){
  :;
}

env_development(){
  exec "${DOCKER_COMPOSE}" \
    -f docker-compose.yml \
    -f docker-compose-dev.yml \
    "${@}"
}

env_blogproduction(){
  check_private_bindings TAILSCALE_BIND
  exec "${DOCKER_COMPOSE}" \
    -f docker-compose.yml \
    -f docker-compose-prod.yml \
    "${@}"
}

env_mailproduction(){
  check_private_bindings HTTPS_BIND
  check_private_hostport SMTPS_PORT SUBMISSION_PORT IMAP_PORT IMAPS_PORT POP_PORT POPS_PORT SIEVE_PORT
  exec "${DOCKER_COMPOSE}" \
    -f mailcow/docker-compose.yml \
    "${@}"
}

env_production(){
  check_private_bindings TAILSCALE_BIND HTTPS_BIND
  check_private_hostport SMTPS_PORT SUBMISSION_PORT IMAP_PORT IMAPS_PORT POP_PORT POPS_PORT SIEVE_PORT
  exec "${DOCKER_COMPOSE}" \
    -f mailcow/docker-compose.yml \
    -f docker-compose.yml \
    -f docker-compose-prod.yml \
    -f docker-compose-mailcow.yml \
    "${@}"
}

verbose=false

encrypt=false
encrypt_password=""
decrypt=false
decrypt_password=""

environment=false

while [[ $# -gt 0 ]]; do
  case "${1}" in
    -v|--verbose)
      verbose=true && shift
    ;;
    -h|--help)
      usage
      exit
    ;;
    -ec|--encrypt)
      encrypt=true && shift
      encrypt_password="${1?missing password}" && shift
    ;;
    -dc|--decrypt)
      decrypt=true && shift
      decrypt_password="${1?missing password}" && shift
    ;;
    --|prod|production)
      environment="env_production" && shift
      break
    ;;
    bprod|blogproduction)
      environment="env_blogproduction" && shift
      break
    ;;
    mprod|mailproduction)
      environment="env_mailproduction" && shift
      break
    ;;
    dev|development)
      environment="env_development" && shift
      break
    ;;
    noop|nooperation)
      environment="env_noop" && shift
      break
    ;;
    *)
      echo "Invalid argument: '${1}'" >&2
      echo >&2
      usage >&2
      exit 1
    ;;
  esac
done

if [ "${environment}" == false ]; then
  echo "Missing environment" >&2
  echo >&2
  usage >&2
  exit 1
fi

if [ "${verbose}" == true ];then
  set -x
fi

if [ "${encrypt}" == true ];then
  (
    set +x
    find \
      "${DIR}/../" \
      -type f \
      -name "*.gpg" \
      -execdir bash -$- -c 'encrypt "${1}" "${2}"' _ "{}" "${encrypt_password}" \;
  )
fi

if [ "${decrypt}" == true ];then
  (
    set +x
    find \
      "${DIR}/../" \
      -type f \
      -name "*.gpg" \
      -execdir bash -$- -c 'decrypt "${1}" "${2}"' _ "{}" "${decrypt_password}" \;
  )
fi

# Build base image
"${DOCKER_COMPOSE}" \
  -f docker-compose-base.yml \
  "build"

# Run envionrment
if [[ $# -eq 0 ]]; then
  ${environment} "up"
else
  ${environment} "${@}"
fi
