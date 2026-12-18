#!/bin/bash
# usage (on the node, as root): pos commands launch NODE --infile node-setup-cx7.sh   (done by testbed-setup.sh setup)
# MoonGen setup for a freshly reset ConnectX-7 node (pact, stoi, avax; debian-trixie), once per reset: packages, the
# MoonGen fork built, huge pages, DPDK configs, CPU governor, flow control off. Prints SETUP-OK at the end.
# stop at the first command that fails
set -e
cd /root
# mlx5 PMD needs libibverbs/libmlx5 at build time, otherwise DPDK silently builds without it ("Found 0 usable
# devices"); libipsec-mb-dev makes DPDK build the software AES-GCM crypto driver used by the IPsec scripts; ethtool
# and perf (for pmu-rotate.sh) are not part of the image
apt-get update -q
apt-get install -y -q libibverbs-dev libipsec-mb-dev ethtool linux-perf
git clone -q --recursive --branch ma-final https://github.com/butzli/MoonGen.git
cd MoonGen
# --noBind: ConnectX (mlx5, bifurcated) needs no vfio binding; the binding step would also bind the Intel DSA
# accelerator (0000:f2:01.0, drv=idxd) to vfio-pci, which hangs in the kernel (D state) and makes the node unusable
# until reset
./build.sh --noBind > /root/build.log 2>&1
./setup-hugetlbfs.sh
# DPDK config, found by MoonGen when started in this directory: the crypto device for the IPsec scripts and, if the
# kernel was booted with isolated CPUs (see testbed-setup.sh), the cores to use: the main task stays on CPU 0, worker
# tasks only get isolated cores (first hardware thread of each); cores = ", n, n, ..." over all isolated ranges
cores=
for r in $(tr , ' ' < /sys/devices/system/cpu/isolated); do
	for n in $(seq ${r%-*} ${r#*-}); do
		[ "$(tr , - < /sys/devices/system/cpu/cpu$n/topology/thread_siblings_list | cut -d- -f1)" = "$n" ] && cores="$cores, $n"
	done
done
# conf FILE CORES [CLI...]: writes one DPDK config, CORES = "main, worker, worker, ..." (no cores line if empty), CLI
# = further DPDK arguments after the crypto device
conf() {
	local f=$1 c=$2; shift 2
	{
		echo 'DPDKConfig {'
		[ -n "$c" ] && echo "	cores = {$c},"
		printf '	cli = { "--vdev=crypto_aesni_gcm0"'; for a; do printf ', "%s"' "$a"; done; echo ' },'
		echo '}'
	} > $f
}
if [ "$(hostname)" = avax ]; then
	# avax: both instances of a test run on this node, one per port of the ConnectX-7, with the appliance between the
	# two ports. Each is its own DPDK process with its own config (MoonGen SCRIPT ... --dpdk-config=FILE, after the
	# script, as libmoon looks for it among the script's arguments): its cores, only its port (-a, so that it is DPDK
	# port 0 in both), its own file prefix, and its share of the huge pages, which --legacy-mem would otherwise take
	# completely (MB per NUMA node). With sub-NUMA clustering (BIOS setting SNC, 4 NUMA nodes) the NIC is on node 2
	# and the cores on nodes 2 and 3; without it (2 nodes) all of them are on node 1. The same 32768 huge pages of
	# 2 MiB in total either way.
	# ESP instance on ens4f0np0 with the first 24 reserved cores (12 TX + 12 RX), cleartext instance on ens4f1np1
	# with the other 24; the main tasks on CPUs 0 and 1 of the first socket. The NIC receives the packets of both
	# directions on its two ports: with the mlx5 default, it discards small packets in its receive buffer from about
	# 50 Mpps per direction on (rx_prio0_buf_discard). Multi-packet receive queues (mprq_en=1) remove this; their
	# vectorised receive path, however, delivers broken ESP packets (ICV and replay failures in about half), hence
	# the scalar one (rx_vec_en=0), which copies packets up to mprq_max_memcpy_len bytes into ordinary mbufs.
	nodes=$(ls -d /sys/devices/system/node/node[0-9]* | wc -l)
	echo $((32768 / nodes)) | tee /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages > /dev/null
	set -- $(echo $cores | tr -d ,)
	esp=$(echo ${*:1:24} | tr ' ' ,); clear=$(echo ${*:25} | tr ' ' ,)
	DEV=mprq_en=1,mprq_max_memcpy_len=256,rx_vec_en=0
	pci() { basename $(readlink /sys/class/net/$1/device); }
	# huge page memory per NUMA node in MB: 4 nodes with SNC, 2 without
	MEM=--socket-mem=1024,1024,6144,6144; [ $nodes = 2 ] && MEM=--socket-mem=1024,12288
	# the device arguments need the long form: DPDK 25.11 does not accept them after -a
	conf dpdk-conf-esp.lua "0,$esp" --allow=$(pci ens4f0np0),$DEV --file-prefix=esp $MEM
	conf dpdk-conf-clear.lua "1,$clear" --allow=$(pci ens4f1np1),$DEV --file-prefix=clear $MEM
else
	conf dpdk-conf.lua "${cores:+0$cores}"
fi
# run all cores at full clock rate from the start: with the default governor (schedutil) a core first has to ramp up
# from 800 MHz when a task starts on it
for f in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do echo performance > $f; done
# Ethernet flow control off on all ConnectX ports (the driver default is on): with it, a receiver that is too slow
# throttles the sender with PAUSE frames, so the send rate depends on the receiver and short stalls of the receiver
# stay hidden; without it, losses have to be read from the packets sent and received or from the hardware counters
# of the NIC (ethtool -S), not from the DPDK counter imissed alone
for i in /sys/class/net/*; do
	[ "$(basename "$(readlink -f $i/device/driver)")" = mlx5_core ] && ethtool -A ${i##*/} rx off tx off || true
done
echo SETUP-OK
