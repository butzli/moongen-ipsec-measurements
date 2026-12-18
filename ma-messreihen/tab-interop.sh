#!/bin/bash
# usage: [RAW=file] tab-interop.sh
# Reproduces Table "tab:interop" (Section 7.1.1): the generator and the receiver against the IPsec implementation of
# the Linux kernel on stoi, tunnel mode, AES-256-GCM, four SAs, 10000 packets per second and SA, 5 s per run.
#   generator -> kernel:  ipsec-gen on pact sends, the kernel of stoi decrypts       (interop/kernel-rx.sh)
#   kernel -> receiver:   the kernel of stoi encrypts, ipsec-sink on pact decrypts   (interop/kernel-tx.sh)
# Each direction with the derived SAs without and with ESN and with SAs negotiated by IKE (always with ESN), with
# 60 and 1400 byte cleartext frames, and once with a wrong key in the kernel, which must make the receiving end
# reject every packet.
# Accepted: UDP datagrams the kernel delivered, resp. packets ipsec-sink decrypted and authenticated;
# rejected: packets that failed the authentication there.
# Prints the table as aligned text; RAW=file appends the output of all runs to file.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts
# wrong key: the last byte of the AES key changed
WRONG=00112233445566778899aabbccddeeff0123456789abcdef0123456789abcdeecafebabe
# sum_matches REGEX: sum of all matches of a Perl regex in the output of the last run ($out), e.g. one line per core
# or per SA; \K starts the number that is summed
sum_matches() { echo "$out" | grep -oP "$1" | awk '{ s += $1 } END { print s + 0 }'; }
# run DIRECTION SAS ESN SWITCH SIZE [KEY]: one row of the table.
#   DIRECTION  rx = generator -> kernel (kernel-rx.sh), tx = kernel -> receiver (kernel-tx.sh)
#   SAS, ESN   only for the row label
#   SWITCH     environment variable for the interop script: ESN=1, IKE=1, or X= for neither
#   SIZE       cleartext frame in bytes; kernel-tx.sh takes the UDP payload (cleartext frame - 42) and a packet count
#   KEY        wrong key for the kernel (only for the row that must reject every packet)
run() {
	local direction=$1 sas=$2 esn=$3 switch=$4 size=$5 key=$6 label sent accepted rejected
	if [ $direction = rx ]; then
		out=$(env $switch bash interop/kernel-rx.sh 4 $size 5 $key 2>&1)
		label="generator -> kernel"
		sent=$(sum_matches 'packets sent: \K[0-9]+')
		accepted=$(sum_matches 'UDP datagrams received: \K[0-9]+')
		rejected=$(sum_matches 'failed \K[0-9]+')
	else
		# kernel -> receiver, 50000 datagrams per SA: sent by udp-send.py, decrypted and rejected by ipsec-sink
		out=$(env $switch bash interop/kernel-tx.sh 4 $((size - 42)) 50000 $key 2>&1)
		label="kernel -> receiver"
		sent=$(sum_matches 'UDP datagrams sent: \K[0-9]+')
		accepted=$(sum_matches 'Total: received [0-9]+, decrypted\+authenticated \K[0-9]+')
		rejected=$(sum_matches 'Total: .*auth/ICV failures \K[0-9]+')
	fi
	[ -n "$RAW" ] && echo "$out" >> "$RAW"
	printf "%-20s %-10s %-4s %-7s %-8s %-9s %s\n" "$label" "$sas" $esn "$size B" $sent $accepted $rejected
}
printf "%-20s %-10s %-4s %-7s %-8s %-9s %s\n" Direction SAs ESN Packet Sent Accepted Rejected
for d in rx tx; do
	for s in 60 1400; do
		run $d derived no X= $s
		run $d derived yes ESN=1 $s
		run $d IKE yes IKE=1 $s
	done
	run $d "wrong key" no X= 60 $WRONG
done
