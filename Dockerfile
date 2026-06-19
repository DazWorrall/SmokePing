# syntax=docker/dockerfile:1.6
#
# SmokePing container image
#
# Build:
#   docker build -t smokeping .
#
# Smoke-test:
#   docker run --rm smokeping smokeping --check
#
# Run (daemon + web UI; ICMP probes need NET_RAW):
#   docker run --rm --cap-add=NET_RAW -p 8080:80 smokeping
#   open http://localhost:8080/smokeping.cgi
#
# Persist data + config:
#   docker run -d --name smokeping --cap-add=NET_RAW -p 8080:80 \
#     -v smokeping-data:/opt/smokeping/data \
#     -v smokeping-etc:/opt/smokeping/etc \
#     smokeping
#
# ---------- builder ----------
FROM debian:bookworm-slim AS builder

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates curl \
        build-essential autoconf automake \
        perl cpanminus \
        rrdtool librrds-perl \
        dma \
        libssl-dev zlib1g-dev \
        libfcgi-perl libcgi-pm-perl libcgi-fast-perl \
        libconfig-grammar-perl libsocket6-perl libio-socket-ssl-perl \
        libdigest-hmac-perl libnet-telnet-perl libnet-openssh-perl \
        libsnmp-perl libnet-ldap-perl libnet-dns-perl \
        libio-pty-perl libwww-perl libauthen-radius-perl \
        libpath-tiny-perl libjson-maybexs-perl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . /src

# Bootstrap autotools, configure, build, install. The thirdparty/ Makefile uses
# cpanm to pull pure-CPAN deps (InfluxDB::HTTP, Object::Result, etc.) into
# /opt/smokeping/lib via install-exec-hook.
RUN ./bootstrap \
 && ./configure --prefix=/opt/smokeping \
 && make \
 && make install

# ---------- runtime ----------
FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        ca-certificates tini \
        perl \
        rrdtool librrds-perl \
        libfcgi-perl libcgi-pm-perl libcgi-fast-perl \
        libconfig-grammar-perl libsocket6-perl libio-socket-ssl-perl \
        libdigest-hmac-perl libnet-telnet-perl libnet-openssh-perl \
        libsnmp-perl libnet-ldap-perl libnet-dns-perl \
        libio-pty-perl libwww-perl libauthen-radius-perl \
        libpath-tiny-perl libjson-maybexs-perl \
        iputils-ping fping \
        traceroute tcptraceroute \
        dnsutils openssh-client \
        dma \
        lighttpd \
    && rm -rf /var/lib/apt/lists/* \
    && ln -s /usr/bin/fping /usr/sbin/fping \
    && chmod u+s /usr/bin/traceroute /usr/bin/tcptraceroute

# Copy the built smokeping tree
COPY --from=builder /opt/smokeping /opt/smokeping

# Lighttpd config + entrypoint
COPY docker/lighttpd.conf /etc/lighttpd/lighttpd.conf
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /opt/smokeping/htdocs/smokeping.fcgi.dist

# Non-root user (smokeping daemon + cgi), prep runtime dirs, seed config
RUN groupadd -r smokeping && useradd -r -g smokeping -d /opt/smokeping -s /usr/sbin/nologin smokeping \
 && mkdir -p /opt/smokeping/data /opt/smokeping/var /opt/smokeping/cache /var/log/lighttpd /var/cache/lighttpd \
 && cp /opt/smokeping/etc/config.dist /opt/smokeping/etc/config \
 && sed -i 's#^cgiurl.*#cgiurl   = http://localhost/smokeping.cgi#' /opt/smokeping/etc/config \
 && chmod 600 /opt/smokeping/etc/smokeping_secrets.dist \
 && chown -R smokeping:smokeping /opt/smokeping/data /opt/smokeping/var /opt/smokeping/cache /opt/smokeping/etc \
 && chown -R smokeping:smokeping /var/log/lighttpd /var/cache/lighttpd

ENV PATH=/opt/smokeping/bin:$PATH
WORKDIR /opt/smokeping

EXPOSE 80
VOLUME ["/opt/smokeping/data", "/opt/smokeping/etc"]

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["both"]
