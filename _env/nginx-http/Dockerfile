FROM debian-dockerize

# Install nginx
#
# nginx-common is pinned too, not just nginx. They are built from one source
# package and nginx depends on an exact-version nginx-common, so pinning only
# nginx breaks the moment a security update lands: apt holds nginx at the pin
# while nginx-common follows the candidate, and the two no longer satisfy each
# other. The pin tracks trixie-security.
ARG nginx_version="1.14.2-2+deb10u3"
RUN set -ex \
    && apt-get update \
    && DEBIAN_FRONTEND=noninteractive \
      apt-get install --no-install-recommends --no-install-suggests -y \
        nginx="${nginx_version}" \
        nginx-common="${nginx_version}"

# Run nginx as root
#USER "${SERVICE_UID}":"${SERVICE_USER}"

EXPOSE 80
EXPOSE 8080

COPY start.sh .
CMD ["./start.sh"]
