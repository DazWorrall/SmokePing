#!/bin/bash
# SmokePing container entrypoint.
#
# Modes (first arg):
#   both        -> run lighttpd + smokeping daemon (default)
#   daemon      -> run just the smokeping daemon, in the foreground
#   web         -> run just lighttpd, in the foreground
#   <anything>  -> exec it directly (passthrough for `docker run smokeping ...`)

set -eu

mode="${1:-both}"

start_web() {
    # lighttpd in the foreground, so tini supervises it.
    /usr/sbin/lighttpd -D -f /etc/lighttpd/lighttpd.conf &
    WEB_PID=$!
}

start_daemon() {
    # Daemon must run as smokeping. NET_RAW capability on the container
    # gives the user the ability to open ICMP sockets via fping.
    su -s /bin/sh -c '/opt/smokeping/bin/smokeping --nodaemon' smokeping &
    SP_PID=$!
}

case "$mode" in
    both)
        start_web
        start_daemon
        # Exit when either child exits.
        wait -n "$WEB_PID" "$SP_PID"
        kill -TERM "$WEB_PID" "$SP_PID" 2>/dev/null || true
        wait || true
        ;;
    web)
        exec /usr/sbin/lighttpd -D -f /etc/lighttpd/lighttpd.conf
        ;;
    daemon)
        exec su -s /bin/sh -c '/opt/smokeping/bin/smokeping --nodaemon' smokeping
        ;;
    smokeping)
        # `docker run smokeping smokeping --check` -> run as smokeping user.
        # Preserve Docker argv exactly; do not reparse it through a shell string.
        shift
        exec su -s /bin/sh -c 'exec "$@"' -- smokeping smokeping /opt/smokeping/bin/smokeping "$@"
        ;;
    *)
        exec "$@"
        ;;
esac
