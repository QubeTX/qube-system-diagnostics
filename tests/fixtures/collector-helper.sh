#!/bin/sh
set -eu

case "${0##*/}" in
    worker)
        export PATH="${0%/*}:$PATH"
        exec "${0%/*}/sd300" "$@"
        ;;
    route) echo 'gateway: 127.0.0.1' ;;
    ip) echo 'default via 127.0.0.1 dev lo' ;;
    ping)
        echo "$$" > "${0%/*}/helper-pid"
        exec /bin/sleep 15
        ;;
    *) exit 1 ;;
esac
