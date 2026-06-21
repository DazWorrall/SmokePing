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
        perl \
        rrdtool librrds-perl \
        dma \
        libssl-dev zlib1g-dev \
        libfcgi-perl libcgi-pm-perl libcgi-fast-perl \
        libconfig-grammar-perl libsocket6-perl libio-socket-ssl-perl \
        libdigest-hmac-perl libnet-telnet-perl libnet-openssh-perl \
        libsnmp-perl libnet-ldap-perl libnet-dns-perl \
        libio-pty-perl libwww-perl libauthen-radius-perl \
        libpath-tiny-perl libjson-maybexs-perl \
        libinfluxdb-lineprotocol-perl \
        libkeyword-simple-perl libparams-util-perl libppi-perl \
        libb-hooks-op-check-perl libmouse-perl libsub-name-perl \
        libdevel-declare-perl libmethod-signatures-perl libany-moose-perl \
        libconst-fast-perl libsafe-isa-perl libtask-weaken-perl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /src
COPY . /src

# Bootstrap autotools and install only the runtime tree. The top-level
# Makefile descends into thirdparty/ and resolves CPAN dependencies from the
# network; the container uses Debian-packaged Perl modules plus checksum-pinned
# CPAN-only InfluxDB modules instead, so CI builds do not download unpinned
# CPAN code before publishing an image.
RUN ./bootstrap \
 && ./configure --prefix=/opt/smokeping \
 && make -C lib install \
 && make -C bin install \
 && make -C etc install \
 && make -C htdocs install \
 && mkdir -p /tmp/cpan-src /tmp/cpan-install \
 && curl -fsSL -o /tmp/cpan-src/Object-Result-0.000003.tar.gz https://cpan.metacpan.org/authors/id/D/DC/DCONWAY/Object-Result-0.000003.tar.gz \
 && echo '01ce06fcf30dd062e42c2ab1917535d7649fe5088f28850ae14fe3ef3a6cb9be  /tmp/cpan-src/Object-Result-0.000003.tar.gz' | sha256sum -c - \
 && curl -fsSL -o /tmp/cpan-src/InfluxDB-HTTP-0.04.tar.gz https://cpan.metacpan.org/authors/id/R/RA/RAPHI/InfluxDB-HTTP-0.04.tar.gz \
 && echo 'd5cbb9c8f56e071772c56526e6e0fcb41a6573b184b9900d348932df5fafe3e3  /tmp/cpan-src/InfluxDB-HTTP-0.04.tar.gz' | sha256sum -c - \
 && tar -xzf /tmp/cpan-src/Object-Result-0.000003.tar.gz -C /tmp/cpan-src \
 && tar -xzf /tmp/cpan-src/InfluxDB-HTTP-0.04.tar.gz -C /tmp/cpan-src \
 && cd /tmp/cpan-src/Object-Result-0.000003 \
 && perl Makefile.PL INSTALL_BASE=/tmp/cpan-install \
 && make test \
 && make install \
 && cd /tmp/cpan-src/InfluxDB-HTTP-0.04 \
 && perl Makefile.PL INSTALL_BASE=/tmp/cpan-install \
 && make test \
 && make install \
 && cp -a /tmp/cpan-install/lib/perl5/. /opt/smokeping/lib/ \
 && rm -rf /tmp/cpan-src /tmp/cpan-install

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
        libinfluxdb-lineprotocol-perl \
        libkeyword-simple-perl libparams-util-perl libppi-perl \
        libb-hooks-op-check-perl libmouse-perl libsub-name-perl \
        libdevel-declare-perl libmethod-signatures-perl libany-moose-perl \
        libconst-fast-perl libsafe-isa-perl libtask-weaken-perl \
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

# Container default config, lighttpd config + entrypoint
COPY docker/config /opt/smokeping/etc/config
COPY docker/lighttpd.conf /etc/lighttpd/lighttpd.conf
COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /opt/smokeping/htdocs/smokeping.fcgi.dist

# Non-root user (smokeping daemon + cgi), prep runtime dirs. The live config is
# container-specific and has no sample Slaves section; leave the sample secrets
# file empty so no hard-coded slave credentials ship in the image.
RUN groupadd -r smokeping && useradd -r -g smokeping -d /opt/smokeping -s /usr/sbin/nologin smokeping \
 && mkdir -p /opt/smokeping/data /opt/smokeping/var /opt/smokeping/cache /var/log/lighttpd /var/cache/lighttpd/uploads \
 && : > /opt/smokeping/etc/smokeping_secrets.dist \
 && chmod 600 /opt/smokeping/etc/smokeping_secrets.dist \
 && chown -R smokeping:smokeping /opt/smokeping/data /opt/smokeping/var /opt/smokeping/cache /opt/smokeping/etc \
 && chown -R smokeping:smokeping /var/log/lighttpd /var/cache/lighttpd

ENV PATH=/opt/smokeping/bin:$PATH
WORKDIR /opt/smokeping

EXPOSE 80
VOLUME ["/opt/smokeping/data", "/opt/smokeping/etc"]

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["both"]
