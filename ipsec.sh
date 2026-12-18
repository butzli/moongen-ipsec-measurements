#!/bin/bash
# usage: [IKE=1 [TUNNELS=n]] [PMU_ROTATE=0] ipsec.sh TXCORES RXCORES [SIZE] [SECS] [EXTRA-ARGS-BOTH] [EXTRA-ARGS-SINK] [EXTRA-ARGS-GEN]
# One IPsec run in one direction: ipsec-gen on pact port 1 -> ipsec-sink on stoi port 1, tunnel mode, AES-256-GCM.
# TXCORES = transmit cores of the generator, one SA each (default 4), RXCORES = receive queues of the sink
# (default 4), SIZE = cleartext frame in bytes without CRC, or imix (default 60), SECS = seconds at the full rate
# (default 8). Prints the summary lines of both ends.
# IKE=1: SAs negotiated by strongSwan (ike/ike-up.sh) instead of the fixed test SAs; TUNNELS=n of them (default:
# one per transmit core), dealt out to the transmit cores in turn.
# PMU_ROTATE=0: without the start-up rotation of the performance counters (pmu-rotate.sh).
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts
# arguments: T, R = transmit cores and receive queues, S = frame size, D = seconds, X = extra arguments of both ends,
# XS, XG = of the sink, of the generator
T=${1:-4}; R=${2:-4}; S=${3:-60}; D=${4:-8}; X=$5; XS=$6; XG=$7
[ -z "$IKE" ] || { bash ike/ike-up.sh ${TUNNELS:-$T}; X="$X --sa-file /root/sas.txt"; }
cat > ipsec-sink.sh <<E2
#!/bin/bash
cd /root/MoonGen && ./build/MoonGen examples/ipsec/ipsec-sink.lua 1 -c $R --sas $T -t $((D + 17)) $X $XS > /root/sink.log 2>&1
grep -E "INFO.*(Queue|Total|NIC|Main)|FATAL|ERROR|WARN|rror" /root/sink.log | cut -c1-220
grep -E "total" /root/sink.log | cut -c1-220
echo SINK-DONE
E2
cat > ipsec-gen.sh <<E2
#!/bin/bash
$(cat pmu-rotate.sh)
rm -f /root/gen.log; [ "${PMU_ROTATE:-1}" = 0 ] || pmurotate /root/gen.log &
cd /root/MoonGen && ./build/MoonGen examples/ipsec/ipsec-gen.lua 1 -c $T -s $S -t $D $X $XG > /root/gen.log 2>&1
grep -E "INFO.*(Core|Encryption)|FATAL|ERROR|WARN|rror" /root/gen.log | cut -c1-220
grep -E "total" /root/gen.log | cut -c1-220
E2
# start the sink without waiting for it; it runs D + 17 s: its head start below, the start-up of the generator, its
# ramp and some spare
r=$(pos commands launch stoi --non-blocking --infile ipsec-sink.sh | tail -1)
# head start for the sink: its MoonGen has to be receiving before the generator sends
sleep 11
# run the generator and wait for it; grep drops the log lines of pos (they start with the year) and empty lines
echo "== pact (ipsec-gen, $T cores/SAs, inner $S B, $D s) $X"
g=$(./prun.sh pact ipsec-gen.sh $((D + 300)) | grep -v -E "^20|^$"); echo "$g"
echo "== stoi (ipsec-sink, $R queues)"
# the sink has already been running for the whole generator run: poll its output every 3 s, at most 40 times, until
# SINK-DONE appears
for i in $(seq 40); do o=$(pos commands show $r 2>&1); echo "$o" | grep -q -E "SINK-DONE" && break; sleep 3; done
echo "$o" | grep -v -E "^20|^$|SINK-DONE"
. ./result-line.sh
result_line pact stoi "$(result_value "$g" 'packets sent: [0-9]*, rate ')" "$(result_value "$g" 'packets sent: ')" "$(result_value "$o" 'Total: received [0-9]*, decrypted+authenticated ')"
