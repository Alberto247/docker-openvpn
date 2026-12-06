#!/bin/bash
set -euo pipefail

image=$1
scratch=$(mktemp -d)
suffix=${scratch##*.}
network="openvpn-test-$suffix"
data="openvpn-data-$suffix"
server="openvpn-server-$suffix"
client="openvpn-client-$suffix"
server_name=vpn-test-server
server_address=10.77.0.1
vpn_subnet=10.77.0.0/24

cleanup() {
    local status=$?
    if (( status != 0 )); then
        if [[ -s "$scratch/pki.log" ]]; then
            cat "$scratch/pki.log" >&2
        fi
        docker logs "$server" >&2 || true
        docker logs "$client" >&2 || true
    fi
    docker rm -f "$client" "$server" >/dev/null 2>&1 || true
    docker network rm "$network" >/dev/null 2>&1 || true
    docker volume rm "$data" >/dev/null 2>&1 || true
    rm -rf -- "$scratch"
}
trap cleanup EXIT

docker network create --internal "$network" >/dev/null
docker volume create "$data" >/dev/null

config_tool() {
    docker run --rm --network none -e EASYRSA_BATCH=1 \
        -v "$data:/etc/openvpn" "$image" "$@"
}

generate_config() {
    config_tool ovpn_genconfig -d -D -s "$vpn_subnet" -u "udp://$server_name"
}

check_tunnel() {
    local scenario=$1
    local output attempt
    docker run -d --name "$server" --network "$network" --network-alias "$server_name" \
        --cap-add=NET_ADMIN --device /dev/net/tun -v "$data:/etc/openvpn" "$image" >/dev/null
    docker create --name "$client" --network "$network" \
        --cap-add=NET_ADMIN --device /dev/net/tun \
        "$image" openvpn --config /client.ovpn --verb 3 >/dev/null
    docker cp "$scratch/$scenario.ovpn" "$client:/client.ovpn"
    docker start "$client" >/dev/null

    for ((attempt=0; attempt<25; attempt++)); do
        output=$(docker logs "$client" 2>&1)
        if [[ "$output" == *"Initialization Sequence Completed"* ]]; then
            break
        fi
        if [[ $(docker inspect -f '{{.State.Running}}' "$client") != true ||
              $(docker inspect -f '{{.State.Running}}' "$server") != true ]]; then
            break
        fi
        sleep 1
    done

    grep -F 'Initialization Sequence Completed' <<< "$output"
    grep -E 'Control Channel: TLSv1\.3,.*key agreement: X25519MLKEM768' <<< "$output"
    docker exec "$client" ping -c 1 -W 3 "$server_address"
    docker rm -f "$client" "$server" >/dev/null
    printf '%s profile passed TLS authentication and tunnel traffic checks.\n' "$scenario"
}

docker run --rm --network none "$image" openvpn --version | sed -n '1p'
umask 077
generate_config
config_tool ovpn_initpki nopass > "$scratch/pki.log" 2>&1
config_tool easyrsa build-client-full smoke-client nopass >> "$scratch/pki.log" 2>&1
config_tool ovpn_getclient smoke-client > "$scratch/current.ovpn"
config_tool cat /etc/openvpn/openvpn.conf > "$scratch/server.conf"

compression='^[[:space:]]*((comp-lzo|compress|allow-compression)([[:space:]]|$)|push[[:space:]]+"(comp-lzo|compress)([[:space:]]|"))'
if grep -Eq "$compression" "$scratch/current.ovpn" "$scratch/server.conf"; then
    echo 'Fresh config unexpectedly enables legacy compression framing.' >&2
    exit 1
fi
check_tunnel current

# Simulate a saved deployment generated before framing was disabled by default.
config_tool bash -ec 'printf "declare -x OVPN_COMP_LZO=0\n" >> "$OPENVPN/ovpn_env.sh"'
generate_config
config_tool grep -Fx 'comp-lzo no' /etc/openvpn/openvpn.conf
config_tool grep -Fx 'push "comp-lzo no"' /etc/openvpn/openvpn.conf
config_tool ovpn_getclient smoke-client > "$scratch/legacy.ovpn"
grep -Fx 'comp-lzo no' "$scratch/legacy.ovpn"
check_tunnel legacy
