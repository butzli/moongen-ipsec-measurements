#!/bin/bash
# usage (on the node): ROLE=peers|gateway [IF=<interface>] [N=<tunnels>] ike-setup.sh
# Configures strongSwan for N tunnels (default 1) on interface IF (default ens4f1np1) and installs it if missing
# (strongswan-swanctl charon-systemd); ike-up.sh runs it on both sides. strongSwan negotiates the SAs that are
# otherwise the fixed test SAs.
# Address plan (thesis, Fig. "Measurement setup with the appliance"): the peers side (pact back to back, the ESP port
# of avax with the appliance) acts as N peers (up to 4094); peer i has the outer address 10.0.0.0 + 1 + i and the
# inner address 192.168.0.0 + 1 + i (so outer 10.0.X.Y belongs to inner 192.168.X.Y), its own IKE SA (IKEv2, test
# PSK) and one child SA in tunnel mode with AES-256-GCM (16 byte ICV) and ESN for its inner address <-> 192.168.16.2.
# The gateway side is the appliance or, back to back, stoi in its place: 10.0.16.1/30 on the port, all peers reached
# through the peers side (10.0.16.2/30) as the one next hop, so that it needs a single neighbour entry; it accepts
# all peers with one connection. With the appliance, 192.168.16.2/30 is the address of the cleartext side and the
# appliance 192.168.16.1/30.
# Proposals and identities follow the standard iked.conf of the appliance's manufacturer (as of 2026-11-05): IKE SA
# AES-256/HMAC-SHA2-256/ECP-256, child SA AES-256-GCM with ECP-256 (PFS) and ESN, IDs "server" (the peers side, of
# the generator) and "genuline" (the gateway side). As all peers use the ID "server", the gateway must not replace an
# IKE SA by a newer one with the same ID (unique = never).
# Establish them with "swanctl --initiate --child ma<i>" on the peers side; the negotiated SPIs and keys are then in
# "ip xfrm state" (ike-sa-file.sh).
# interface, number of tunnels, test PSK
IF=${IF:-ens4f1np1}
N=${N:-1}
SECRET=moongen-interop-test
# install strongSwan once; not started at boot, as it only runs between ike-up.sh and ike-down.sh
if ! command -v swanctl > /dev/null; then
	DEBIAN_FRONTEND=noninteractive apt-get install -y strongswan-swanctl charon-systemd
	systemctl disable strongswan
fi
# the addresses before strongSwan starts: while it runs, every new address makes it re-check all its IKE SAs, which
# stalls the negotiation of 1024 tunnels; on the peers side in one batch (N single calls of ip take minutes for 1024 peers)
if [ "$ROLE" = peers ]; then
	# peers side: the transfer address, and per peer its outer address on the port and its inner address on lo
	{
		echo "addr replace 10.0.16.2/30 dev $IF"
		for i in $(seq 0 $((N - 1))); do
			XY=$(((1 + i) / 256)).$(((1 + i) % 256))
			echo "addr replace 10.0.$XY/32 dev $IF"
			echo "addr replace 192.168.$XY/32 dev lo"
		done
	} | ip -batch -
else
	ip addr replace 10.0.16.1/30 dev $IF
	ip addr replace 192.168.16.2/32 dev lo
	ip route replace 10.0.0.0/20 via 10.0.16.2 dev $IF
fi
# 32 worker threads instead of 16: every running "swanctl --initiate" (ike-up.sh) holds one until its tunnel is up, so
# with as many parallel initiations as threads none is left for the responses and the negotiation stalls
echo 'charon { threads = 32 }' > /etc/strongswan.d/ma-threads.conf
# the restart drops the SAs of an earlier run; then the SA and policy tables of the kernel are emptied
systemctl restart strongswan
sleep 1
ip xfrm state flush
ip xfrm policy flush
# the configuration /etc/swanctl/conf.d/ma.conf: on the peers side one connection ma<i> per peer, initiated by
# ike-up.sh; on the gateway side one connection ma for all peers (unique = never, see above); rekey_time 24 h, so
# that strongSwan itself does not rekey during a series; replay window 64 packets
# mobike = no: otherwise every IKE_AUTH message lists all addresses of the node (N(ADD_4_ADDR), over 12 KB with 1024
# peers); the peers do not move
{
	echo "connections {"
	if [ "$ROLE" = peers ]; then
		for i in $(seq 0 $((N - 1))); do
			XY=$(((1 + i) / 256)).$(((1 + i) % 256))
			cat <<E2
	ma$i {
		version = 2
		local_addrs = 10.0.$XY
		remote_addrs = 10.0.16.1
		proposals = aes256-sha256-ecp256
		rekey_time = 24h
		mobike = no
		local {
			auth = psk
			id = server
		}
		remote {
			auth = psk
			id = genuline
		}
		children {
			ma$i {
				mode = tunnel
				local_ts = 192.168.$XY/32
				remote_ts = 192.168.16.2/32
				esp_proposals = aes256gcm16-ecp256-esn
				rekey_time = 24h
				replay_window = 64
			}
		}
	}
E2
		done
	else
		cat <<E2
	ma {
		version = 2
		local_addrs = 10.0.16.1
		remote_addrs = 10.0.0.0/20
		proposals = aes256-sha256-ecp256
		rekey_time = 24h
		mobike = no
		unique = never
		local {
			auth = psk
			id = genuline
		}
		remote {
			auth = psk
			id = server
		}
		children {
			ma {
				mode = tunnel
				local_ts = 192.168.16.2/32
				remote_ts = 192.168.0.0/20
				esp_proposals = aes256gcm16-ecp256-esn
				rekey_time = 24h
				replay_window = 64
			}
		}
	}
E2
	fi
	echo "}"
	echo "secrets { ike-ma { secret = \"$SECRET\" } }"
} > /etc/swanctl/conf.d/ma.conf
swanctl --load-all 2>&1 | grep -v plugin
