#!/bin/bash
# usage: [IKE=1|ESN=1] kernel-rx.sh SAS [SIZE] [SECS] [KERNEL-KEY]
# Interop test: ipsec-gen on pact port 1 -> the Linux kernel of stoi decrypts; SAS SAs and generator cores (default
# 1), 10000 packets per second and SA, SIZE = cleartext frame in bytes without CRC (default 60), SECS seconds
# (default 5); KERNEL-KEY (hex key + salt) only to test with a wrong key.
# The SAs are the fixed test SAs, set in the kernel by hand (kernel-rx-setup.sh; ESN=1: with extended sequence
# numbers), or with IKE=1 the ones negotiated by strongSwan (../ike/ike-up.sh, always with ESN).
# Prints the summary of the generator, the UDP datagrams the kernel delivered (udp-count.py), the packets per SA and
# the XFRM error counters that changed.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts/interop
# arguments: N = SAs, S = frame size, D = seconds, K = key for the kernel
N=${1:-1}; S=${2:-60}; D=${3:-5}; K=$4
# destination MAC of the generator: stoi ens4f1np1; the kernel does not accept unicast IP in a broadcast frame
MAC=e8:9e:49:68:6b:79
ssh stoi "pkill python3"
if [ -n "$IKE" ]; then
	# IKE=1: negotiated SAs, strongSwan stays up as the kernel of stoi holds them; tunnel destination = gateway address
	KEEP=1 bash ../ike/ike-up.sh $N
	SA="--sa-file /root/sas.txt"; DST=10.0.16.1
else
	ssh stoi "N=$N ESN=$ESN ${K:+KEY=$K} bash -s" < kernel-rx-setup.sh > /dev/null
	SA="-c $N ${ESN:+--esn}"; DST=192.168.1.1
fi
# udp-count.py to stoi, started there in the background for at most SECS + 90 s, after a copy of the XFRM error counters
ssh stoi "cat > /root/udp-count.py" < udp-count.py
ssh stoi "cat /proc/net/xfrm_stat > /root/xfrm_stat.before; nohup python3 /root/udp-count.py $((D + 90)) ${IKE:+ike} > /root/udp.log 2>&1 < /dev/null &"
echo "== pact (ipsec-gen, $N cores/SAs${IKE:+ negotiated by IKE}, inner $S B, $D s)"
ssh pact "cd /root/MoonGen; ./build/MoonGen examples/ipsec/ipsec-gen.lua 1 $SA -s $S -t $D -r $(awk "BEGIN { print $N * 0.01 }") --dst-mac $MAC > /root/gen.log 2>&1
grep -E 'INFO.*(Core|Encryption)|FATAL|ERROR|WARN|rror' /root/gen.log | cut -c1-220"
# on stoi: udp-count.py ended after the last packets (SIGTERM prints its counts), the packet and failure counters of
# the SAs, and the XFRM error counters that changed
echo "== stoi (kernel: UDP datagrams delivered, packets per SA, XFRM error counters that changed)"
ssh stoi "sleep 4; pkill python3; sleep 1; cat /root/udp.log
ip -s xfrm state list dst $DST | grep -E '^src|\(packets\)|failed' | grep -v limit
paste /root/xfrm_stat.before /proc/net/xfrm_stat | awk '\$2 != \$4 { print \$1, \$4 - \$2 }'"
[ -z "$IKE" ] || bash ../ike/ike-down.sh
