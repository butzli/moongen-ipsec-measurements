#!/bin/bash
# usage: ./setup/testbed-setup.sh setup [NODE...]          set kernel boot parameters, reset the nodes (default: pact stoi),
#                                                         set up MoonGen on each
#        ./setup/testbed-setup.sh test [TX] [RX] [SECS]    send udp-load TX -> RX over ens4f1np1 (DPDK port 1)
# Sets up the testbed nodes for the measurements, or tests two of them with a simple load.
# Run on coinbase (needs node-setup-cx7.sh in the same directory); requires an active calendar entry and an
# allocation containing the nodes.
cd "$(dirname "$0")"
case "$1" in
setup)
	shift; NODES=${*:-pact stoi}
	# reserve the cores of the MoonGen tasks: no scheduler balancing, timer tick, RCU callbacks or interrupts there;
	# without this, kernel work repeatedly interrupts a receive task and its RX queue overflows
	# pact, stoi: 30 of the 32 cores (CPUs 2-31 and their sibling threads 34-63), cores 0-1 stay with the OS
	# avax: the 48 cores of the second socket, to which the ConnectX-7 is attached (CPUs 48-95 and their sibling
	# threads 144-191, NUMA nodes 2 and 3 with SNC, node 1 without); the first socket stays with the OS and the main tasks
	# transparent_hugepage=never: otherwise the kernel thread khugepaged merges memory pages of the MoonGen process
	# into huge pages every 10 s and stalls all its tasks for 0.5-2 ms each time (TLB flushes on all cores, blocked
	# page faults); without flow control the RX queues overflow during such a stall
	runs=
	for n in $NODES; do
		case $n in
		avax) ISO=48-95,144-191; OS=0-47,96-143 ;;
		*) ISO=2-31,34-63; OS=0-1,32-33 ;;
		esac
		pos nodes bootparameter $n isolcpus=$ISO nohz_full=$ISO rcu_nocbs=$ISO irqaffinity=$OS psi=0 transparent_hugepage=never
		runs="$runs $(pos nodes reset $n --non-blocking | tail -1)"
	done
	for r in $runs; do pos commands await "$r" > /dev/null; done
	echo "reset done"
	runs=
	for n in $NODES; do runs="$runs $(pos commands launch $n --infile node-setup-cx7.sh --non-blocking | tail -1)"; done
	set -- $NODES
	for r in $runs; do pos commands await "$r" | tail -1 | sed "s/^/$1: /"; shift; done
	;;
test)
	TX=${2:-pact}
	RX=${3:-stoi}
	SECS=${4:-10}
	PORT=1
	# receiver: moongen-simple udp-load on RX without waiting, ended by timeout after SECS + 30 s
	rx=$(pos commands launch "$RX" --non-blocking -- bash -c \
		"cd /root/MoonGen && timeout -s INT $((SECS + 30)) ./moongen-simple start udp-load::$PORT 2>&1 | grep -E 'total|ERROR'" | tail -1)
	# head start for the receiver: its DPDK initialisation
	sleep 15
	echo "== $TX (TX) =="
	pos commands launch -v "$TX" -- bash -c \
		"cd /root/MoonGen && timeout -s INT $((SECS + 30)) ./moongen-simple start udp-load:$PORT::timeLimit=${SECS}s 2>&1 | grep -E 'total|ERROR'"
	echo "== $RX (RX) =="
	pos commands await "$rx"
	;;
*)
	sed -n '/^[^#]/q; 2,$p' "$0"
	exit 1
	;;
esac
