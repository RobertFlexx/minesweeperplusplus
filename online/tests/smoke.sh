#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
tmp=$(mktemp -d)
pid=
cleanup() {
    if [ -n "$pid" ]; then
        kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM
start() {
    "$root/build/ms-server" -listen 127.0.0.1:0 -data "$tmp/accounts.json" >"$tmp/server.log" 2>&1 &
    pid=$!
    addr=
    i=0
    while [ "$i" -lt 100 ]; do
        addr=$(sed -n 's/.*Listening on \(127\.0\.0\.1:[0-9][0-9]*\)$/\1/p' "$tmp/server.log")
        [ -z "$addr" ] || break
        if ! kill -0 "$pid" 2>/dev/null; then
            cat "$tmp/server.log"
            exit 1
        fi
        i=$((i + 1))
        sleep 0.05
    done
    if [ -z "$addr" ]; then
        cat "$tmp/server.log"
        exit 1
    fi
}
start
"$root/build/ms-bridge-smoke" "http://$addr"
# Kill without the normal checkpoint and recover the acknowledged account.
kill -KILL "$pid"
wait "$pid" 2>/dev/null || :
pid=
start
"$root/build/ms-bridge-smoke" "http://$addr" recover
kill "$pid"
wait "$pid"
pid=
"$root/build/ms-server" -data "$tmp/accounts.json" -backup "$tmp/backup.json"
"$root/build/ms-server" -data "$tmp/backup.json" -check-data
