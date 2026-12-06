#!/bin/sh
# Starts radiantd with a configuration written from the environment at each start.
#
# The settings the container depends on (network, ports, binds, RPC credentials) go into
# radiant.conf, which is rewritten every time. Everything else belongs in user.conf, which is
# created once with a few defaults and then left to the user. radiant.conf is the default
# name, so radiant-cli in the container finds the RPC settings without being told.
#
# A settings page can write SETTINGS_FILE and stop the node over RPC: radiantd is then started
# again with the new settings. Stopping the container still stops it for good.
set -eu

DATA="${RADIANT_DATA:-/data/radiant}"
NETWORK="${RADIANT_NETWORK:-main}"
P2P_PORT="${P2P_PORT:-7333}"
RPC_PORT="${RPC_PORT:-7332}"
SETTINGS_FILE="${SETTINGS_FILE:-/data/settings/settings.conf}"

: "${RPC_USER:?RPC_USER is not set}"
: "${RPC_PASS:?RPC_PASS is not set}"

case "${NETWORK}" in
    main) chain_opt= ;;
    test) chain_opt=testnet=1 ;;
    regtest) chain_opt=regtest=1 ;;
    *) echo "RADIANT_NETWORK must be main, test or regtest" >&2; exit 1 ;;
esac

mkdir -p "${DATA}"

if [ ! -f "${DATA}/user.conf" ]; then
    cat > "${DATA}/user.conf" <<'END'
# Your own settings. The container writes radiant.conf at each start and reads this file
# from it; do not repeat the network, port, bind, rpc* or zmq* settings here.

# Memory for the UTXO cache, in MiB. Raise it on a device with more memory to sync faster.
dbcache=1000
END
fi

write_conf() {
    umask 077
    conf="${DATA}/radiant.conf"
    {
        echo "# Written by the container at each start. Changes here are lost; use user.conf."
        if [ -n "${chain_opt}" ]; then echo "${chain_opt}"; fi
        echo "server=1"
        echo "printtoconsole=1"
        echo "rpcallowip=127.0.0.1"
        if [ -n "${RPC_ALLOW:-}" ]; then echo "rpcallowip=${RPC_ALLOW}"; fi
        echo "rpcuser=${RPC_USER}"
        echo "rpcpassword=${RPC_PASS}"
        # Radiant Core refuses RPC requests whose Host header is a name it does not know (a guard
        # against DNS rebinding); other containers reach it by name, so those names are listed
        for host in ${RPC_ALLOW_HOST:-}; do echo "rpcallowhost=${host}"; done
        # Block and transaction notifications for indexers such as ElectrumX. ZMQ has no
        # password: keep the port on the container network, never publish it.
        if [ -n "${ZMQ_PORT:-}" ]; then
            echo "zmqpubhashblock=tcp://0.0.0.0:${ZMQ_PORT}"
            echo "zmqpubrawtx=tcp://0.0.0.0:${ZMQ_PORT}"
        fi
        # From the settings page. Only these keys with whole-number values are taken; being
        # read before user.conf, they win over the same keys there.
        if [ -f "${SETTINGS_FILE}" ]; then
            echo "# From ${SETTINGS_FILE}"
            grep -E '^(listen|maxconnections|maxuploadtarget|blocksonly|dbcache|maxmempool|txindex|prune)=[0-9]{1,7}$' \
                "${SETTINGS_FILE}" || true
            # The public address to advertise: an IPv4 or IPv6 address, checked by the page
            grep -E '^externalip=[0-9A-Fa-f:.]{2,45}$' "${SETTINGS_FILE}" || true
        fi
        echo "includeconf=user.conf"
        echo
        # Settings that apply to one network only belong in that network's section
        echo "[${NETWORK}]"
        echo "port=${P2P_PORT}"
        # radiantd refuses to start with a bind and listen=0, so no bind when the settings page
        # turns incoming connections off
        if ! { [ -f "${SETTINGS_FILE}" ] && grep -qx 'listen=0' "${SETTINGS_FILE}"; }; then
            echo "bind=0.0.0.0:${P2P_PORT}"
        fi
        echo "rpcport=${RPC_PORT}"
        echo "rpcbind=0.0.0.0"
    } > "${conf}"
}

# radiantd handles SIGTERM itself and flushes its databases; the trap passes the signal on
stopping=0
pid=
trap 'stopping=1; if [ -n "${pid}" ]; then kill -TERM "${pid}" 2>/dev/null || true; fi' TERM INT

while :; do
    write_conf
    radiantd -datadir="${DATA}" "$@" &
    pid=$!
    # A trapped signal ends wait early; wait again until radiantd itself has exited
    status=0
    wait "${pid}" || status=$?
    while kill -0 "${pid}" 2>/dev/null; do
        status=0
        wait "${pid}" || status=$?
    done
    pid=
    # Stopped by the container, or failed: leave it to Docker's restart policy
    if [ "${stopping}" = 1 ] || [ "${status}" -ne 0 ]; then exit "${status}"; fi
    # Stopped over RPC (as the settings page does): start again with the current settings.
    # Arguments are for the first start only, so a -reindex is not repeated.
    set --
    echo "radiantd stopped; starting it again"
    sleep 2
done
