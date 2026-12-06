#!/bin/bash
set -e

testAlias+=(
	[kylemanna/openvpn]='openvpn'
)

globalTests+=(basic)

imageTests+=(
	[openvpn]='
	paranoid
        conf_options
        client
        dual-proto
        otp
	iptables
	revocation
	'
)
