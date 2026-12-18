#!/bin/bash
# usage: [KEEP=1] [DUT=1] ike-up.sh [TUNNELS]
# Starts strongSwan on pact and stoi, negotiates TUNNELS tunnels between them (default 1; IKEv2, see ike-setup.sh),
# writes the SAs of both directions to /root/sas.txt on both nodes and stops strongSwan again. Every MoonGen script
# then uses them with "--sa-file /root/sas.txt" instead of the fixed test SAs, e.g.
#   ./ipsec.sh 8 8 60 30 "--sa-file /root/sas.txt"            (ipsec-gen on pact -> ipsec-sink on stoi)
#   ./transceiver.sh 8 8 40 30 60 --sa-file /root/sas.txt     (ipsec-transceiver on both nodes)
# KEEP=1 leaves strongSwan running: needed when the peer of the MoonGen script holds the SAs itself (kernel, DUT),
# because stopping strongSwan deletes them there; stop it with ike-down.sh after the run. Such a peer also needs
# new SAs for every run: the senders start with sequence number 1 again, which it rejects as replay.
# DUT=1: the appliance between the two ports of avax (address plan in ike-setup.sh) is the IKE peer: only avax
# negotiates, on its ESP port ens4f0np0, and gets /root/sas.txt; its cleartext port ens4f1np1 gets 192.168.16.2/30,
# so that its kernel answers the ARP requests of the appliance there; implies KEEP=1. The appliance has fixed peers
# (one per tunnel, 2048 stored) and initiates the tunnels itself, so avax only answers: after strongSwan is up,
# "ikectl reset sa" on the appliance (DUTSSH, default via the SSH master on coinbase) flushes its SAs and it negotiates
# them anew; the script waits until TUNNELS child SAs are installed or none was added for 90 s (the appliance sets up
# about 3 to 5 tunnels per second). Before that, a ping from the cleartext port gives the appliance the ARP entry of
# 192.168.16.2, which its FPGA stores with every SA when loading it; without it, the FPGA drops all decrypted packets.
# Run on coinbase in ~/pos-scripts.
cd ~/pos-scripts/ike
N=${1:-1}
DUTSSH=${DUTSSH:-ssh -o ControlPath=$HOME/.ssh/dut.sock root@172.16.128.31}
if [ -n "$DUT" ]; then
	# DUT=1: avax is the peers side on its ESP port and the only node; strongSwan stays up
	KEEP=1; PEERS=avax; IF=ens4f0np0; NODES=avax
	# new SAs: their sequence numbers start at 1 again (transceiver.sh, KEEPSAS), so the old sequence file goes;
	# the cleartext port gets its address and pings the appliance (ARP entry, see above); no route to the inner
	# addresses via the appliance: on avax they are local addresses of the ESP side (lo)
	ssh avax "rm -f /root/seq.txt; ip addr replace 192.168.16.2/30 dev ens4f1np1; ping -c 2 -W 1 -I ens4f1np1 192.168.16.1 > /dev/null"
else
	PEERS=pact; IF=ens4f1np1; NODES="pact stoi"
	ssh stoi "ROLE=gateway N=$N bash -s" < ike-setup.sh > /dev/null 2>&1
fi
ssh $PEERS "ROLE=peers IF=$IF N=$N bash -s" < ike-setup.sh > /dev/null 2>&1
if [ -n "$DUT" ]; then
	# DUT=1: the appliance flushes its SAs and initiates all tunnels; every 2 s the number of child SAs installed on
	# avax, until all N are up or none was added for 90 s (tl = time of the last change)
	$DUTSSH "ikectl reset sa" > /dev/null
	t0=$(date +%s); last=-1; tl=$t0
	while :; do
		up=$(ssh avax "swanctl --list-sas 2>/dev/null | grep -c INSTALLED"); now=$(date +%s)
		[ "$up" -ne "$last" ] && { last=$up; tl=$now; }
		{ [ "$up" -ge "$N" ] || [ $((now - tl)) -ge 90 ]; } && break
		sleep 2
	done
	echo "$up of $N tunnels established by the appliance after $((tl - t0)) s"
else
	# back to back: pact initiates all tunnels, 8 negotiations at a time (one after the other, 1024 tunnels take
	# minutes; see the threads in ike-setup.sh); prints the number established and any errors
	ssh $PEERS "seq 0 $((N - 1)) | xargs -P 8 -I{} swanctl --initiate --child ma{} 2>&1 | grep -E 'CHILD_SA.*established|fail|error' | grep -v plugin | awk '/established/ { n++; next } { print } END { print n + 0, \"of $N tunnels established\" }'"
fi
# SA file /root/sas.txt on each node from its kernel (ike-sa-file.sh with the role of the node), and the number of
# SAs per direction in it
for node in $NODES; do
	role=peers; [ $node = $PEERS ] || role=gateway
	ssh $node "ROLE=$role bash -s > /root/sas.txt; echo $node: \$(grep -c ^out /root/sas.txt) SAs out, \$(grep -c ^in /root/sas.txt) SAs in" < ike-sa-file.sh
done
[ -n "$KEEP" ] || bash ike-down.sh
