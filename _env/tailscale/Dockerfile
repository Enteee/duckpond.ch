FROM debian-dockerize

# tailscaled, from the static tarball rather than a distribution package: it is
# the build Tailscale themselves ship, it is pinned here by version and
# sha256, and it does not depend on what Debian happens to carry this release.
#
# iptables and iproute2 are not optional -- tailscaled creates tailscale0 and
# installs its own ts-input/ts-forward chains, and this container shares the
# host's network namespace, so those are the host's interface and rules.
ARG tailscale_version="1.106.6"
ARG tailscale_sha256="c5913f5e0ffe507759df6bdc318c6668b808dd798dd48ccdb085403c3b702eb7"
RUN set -ex \
    && apt-get update \
    && DEBIAN_FRONTEND=noninteractive \
      apt-get install --no-install-recommends --no-install-suggests -y \
        ca-certificates \
        wget \
        iptables \
        iproute2 \
    && wget "https://pkgs.tailscale.com/stable/tailscale_${tailscale_version}_amd64.tgz" \
    && echo "${tailscale_sha256}  tailscale_${tailscale_version}_amd64.tgz" | sha256sum -c - \
    && tar -xzf "tailscale_${tailscale_version}_amd64.tgz" \
    && install -m 0755 "tailscale_${tailscale_version}_amd64/tailscaled" /usr/local/sbin/tailscaled \
    && install -m 0755 "tailscale_${tailscale_version}_amd64/tailscale" /usr/local/bin/tailscale \
    && rm -rf \
      "tailscale_${tailscale_version}_amd64.tgz" \
      "tailscale_${tailscale_version}_amd64" \
    && apt-get purge --assume-yes wget \
    && apt-get autoremove --assume-yes \
    && rm -rf /var/lib/apt/lists/*

# Make service writable directories
RUN set -ex \
  && SERVICE_WRITABLE_DIRS=( \
    "/rw/tailscale" \
  ) \
  && mkdir -p "${SERVICE_WRITABLE_DIRS[@]}"

# No USER: tailscaled needs NET_ADMIN and /dev/net/tun, and it is the only
# container here that is not a plain network service.

# The WireGuard port. Not published by the compose file, because this runs with
# the host's network namespace.
EXPOSE 41641/udp

COPY start.sh .
CMD ["./start.sh"]
