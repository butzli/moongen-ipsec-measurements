#!/bin/bash
# usage: cleartext.sh TXCORES RXCORES [SIZE] [SECS] [EXTRA-ARGS-GEN] [EXTRA-ARGS-SINK]
# One cleartext run in one direction: plain-gen on pact port 1 -> plain-sink on stoi port 1.
# TXCORES = transmit cores of the generator, one flow each (default 4), RXCORES = receive queues of the sink
# (default 4), SIZE = cleartext frame in bytes without CRC, or imix (default 60), SECS = seconds at the full rate
# (default 8). Prints the summary lines of both ends.
# Run on coinbase in ~/pos-scripts after ./setup/testbed-setup.sh setup.
cd ~/pos-scripts
T=${1:-4}; R=${2:-4}; S=${3:-60}; D=${4:-8}; XG=$5; XS=$6
cat > cleartext-sink.sh <<E2
#!/bin/bash
cd /root/MoonGen && ./build/MoonGen examples/ipsec/plain-sink.lua 1 -c $R -n $T -t $((D + 17)) $XS > /root/sink.log 2>&1
grep -E "INFO.*(Flow|Total|NIC)|FATAL|ERROR|WARN|rror" /root/sink.log | cut -c1-200
grep -E "^\[.*RX.*total" /root/sink.log | cut -c1-200
E2
cat > cleartext-gen.sh <<E2
#!/bin/bash
cd /root/MoonGen && ./build/MoonGen examples/ipsec/plain-gen.lua 1 -c $T -s $S -t $D $XG > /root/gen.log 2>&1
grep -E "INFO.*(Core|Total)|FATAL|ERROR|WARN|rror" /root/gen.log | cut -c1-200
grep -E "^\[.*TX.*total" /root/gen.log | cut -c1-200
E2
# start the sink without waiting for it; it runs D + 17 s: its head start below, the start-up of the generator, its
# ramp and some spare
r=$(pos commands launch stoi --non-blocking --infile cleartext-sink.sh | tail -1)
# head start for the sink: its MoonGen has to be receiving before the generator sends
sleep 10
# run the generator and wait for it; grep drops the log lines of pos (they start with the year)
echo "== pact (gen, $T cores, $S B, $D s)"
g=$(./prun.sh pact cleartext-gen.sh $((D + 300)) | grep -v -E "^20"); echo "$g"
echo "== stoi (sink, $R queues)"
# the sink has already been running for the whole generator run: poll its output every 3 s, at most 40 times, until
# its summary or an error appears
for i in $(seq 40); do o=$(pos commands show $r 2>&1); echo "$o" | grep -q -E "Total:|FATAL|rror" && break; sleep 3; done
echo "$o" | grep -v -E "^20"
. ./result-line.sh
result_line pact stoi "$(result_value "$g" 'Total: sent [0-9]*, rate ')" "$(result_value "$g" 'Total: sent ')" "$(result_value "$o" 'Total: flows [0-9]*, received ')"
