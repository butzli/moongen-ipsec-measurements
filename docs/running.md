# Running

[← README](../README.md) · **Running** · [Reading the results](results.md) · [Measurement series](thesis.md)

**On this page:** [Setup](#setup) · [How a run works](#how-a-run-works) · [One direction](#one-direction) · [Both directions](#both-directions) · [With the appliance](#with-the-appliance) · [Switches](#switches) · [Keys and IKE](#keys-and-ike) · [Traffic](#traffic) · [Interop with the Linux kernel](#interop-with-the-linux-kernel)

## Setup

Everything runs on the management host `coinbase` in `~/pos-scripts`. It needs an active calendar entry and an allocation that contains the nodes.

```bash
./setup/testbed-setup.sh setup               # pact and stoi
./setup/testbed-setup.sh setup avax          # avax, for the appliance
```

`setup` sets the kernel boot parameters, resets the nodes and runs `setup/node-setup-cx7.sh` on each: packages, the MoonGen fork with libmoon and DPDK, huge pages, DPDK configs, flow control off. The boot parameters give MoonGen [reserved cores](#setup "isolcpus, nohz_full, rcu_nocbs: the kernel keeps its own work off these cores") and switch transparent huge pages off; on `pact` and `stoi` the kernel keeps cores 0 and 1 (with their hyperthreads), on `avax` the first socket.

After a reset of the nodes, run `setup` again.

The scripts reach the nodes in two ways: through `pos` for the setup and for the runs back to back (`pos commands launch`), and by `ssh` where both ends on `avax` must start at the same instant (`DUT=1`) and for short commands such as IKE, SA files and the interop tests.

## How a run works

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="img/run-flow-dark.svg">
  <img src="img/run-flow-light.svg" alt="Which script calls which: a measurement series calls trial-loss-by-rate.sh or ipsec.sh/cleartext.sh; trial-loss-by-rate.sh calls transceiver.sh, which calls ike-up.sh (IKE=1, DUT=1) and transceiver-node.sh per end, which runs ipsec-transceiver or plain-transceiver; ipsec.sh and cleartext.sh run ipsec-gen to ipsec-sink or plain-gen to plain-sink" width="100%">
</picture>

Each layer adds one thing: `transceiver.sh` starts both ends and collects their counters into one result line, `trial-loss-by-rate.sh` turns that line into the loss per end, and the measurement series repeat trials by rate, number of cores or packet size.

## One direction

```bash
./ipsec.sh TXCORES RXCORES [SIZE] [SECS] [EXTRA-ARGS-BOTH] [EXTRA-ARGS-SINK] [EXTRA-ARGS-GEN]
./cleartext.sh TXCORES RXCORES [SIZE] [SECS] [EXTRA-ARGS-GEN] [EXTRA-ARGS-SINK]
```

A generator on `pact` sends to a receiver on `stoi`, without a rate limit unless the extra arguments set one (`"-r 40"` = 40 Mpps). Each transmit core sends one SA (or flow), the receiver has RXCORES queues; SIZE is the cleartext frame in bytes without CRC, or `imix` (default 60), SECS the seconds at the full rate (default 8). The receiver starts first and runs a little longer, so that neither end of the run shows up as loss. Both print their summary lines.

## Both directions

```bash
./transceiver.sh TXCORES RXCORES RATE-MPPS [SECS] [SIZE] [EXTRA-ARGS-BOTH]
```

Both nodes run a transceiver that sends RATE-MPPS and receives the traffic of the other on the same port; TXCORES and RXCORES are per node. The senders wait 2 s before sending and the receivers keep running 2 s after them, so that the two ends need not start at the same instant. The output is one [result line](results.md#the-result-line) with the counters of both ends, then diagnostic lines.

`ipsec.sh` and `transceiver.sh` start [`pmu-rotate.sh`](#both-directions "On the reserved cores, the transmit cores of the IPsec generator often stay at a lower send level, waiting for their store buffer; briefly reprogramming the performance counters ends this state") on the transmit cores once the first packets are out; `PMU_ROTATE=0` leaves it out.

## With the appliance

With `DUT=1`, `transceiver.sh` (and every script that calls it) runs both ends on `avax`:

| End | Port of `avax` | Sends | Receives |
|---|---|---|---|
| `esp` | `ens4f0np0` | ESP, on SAs negotiated with the appliance by IKE | the ESP traffic the appliance encrypted |
| `clear` | `ens4f1np1` | cleartext UDP, one flow to the inner address of each tunnel | the traffic the appliance decrypted |

The two ends are separate DPDK processes, each with its own DPDK config (`dpdk-conf-esp.lua`, `dpdk-conf-clear.lua` from the setup). The frames must be addressed to the ports of the appliance, and `ike-up.sh` resets the SAs on the appliance, so a run needs an SSH master connection to the appliance at `~/.ssh/dut.sock` and its MACs:

```bash
DUT=1 TUNNELS=12 TX2=12 RX2=12 DSTMAC_1=<MAC of gln0> DSTMAC_2=<MAC of gln1> ./transceiver.sh 12 12 80 60
```

> [!NOTE]
> The measurement series with the appliance read the MACs from the appliance themselves; only single runs need `DSTMAC_1` and `DSTMAC_2`. With `KEEPSAS=1`, one negotiation serves a whole series instead of one per run ([Keys and IKE](#keys-and-ike)).

## Switches

Switches are environment variables in front of the call, e.g. `IKE=1 TUNNELS=64 ./transceiver.sh 15 15 90 30`.

### For every run script

| Switch | Effect |
|---|---|
| `IKE=1` | SAs negotiated by strongSwan instead of the fixed test SAs ([Keys and IKE](#keys-and-ike)) |
| `TUNNELS=n` | with `IKE=1` or `DUT=1`: n tunnels (up to 4094) instead of one per transmit core, dealt out to the transmit cores in turn |
| `PMU_ROTATE=0` | without `pmu-rotate.sh` |
| `RAW=file` | the measurement series append the full output of all runs to file |

### For transceiver.sh

| Switch | Effect |
|---|---|
| `CLEARTEXT=pact`, `stoi` or `both` | that node runs `plain-transceiver.lua` (cleartext UDP) instead of `ipsec-transceiver.lua`: `both` for a cleartext run between the nodes, one node as the cleartext side of a device in between |
| `DUT=1` | both ends on `avax` with the appliance in between ([With the appliance](#with-the-appliance)); implies `IKE=1` |
| `TX2=`, `RX2=` | with `DUT=1`: transmit and receive cores of the `clear` end (default: those of the `esp` end) |
| `X2="…"` | with `DUT=1`: extra arguments for the `clear` end alone |
| `PG2="G:MAX … G"` | with `DUT=1`: [pacing group](#for-transceiversh "only every G-th packet carries a send time for the NIC, the ones in between follow it back to back") of the `clear` end by rate: the first G whose MAX (Mpps) is at least the rate, else the last G (default 4) |
| `KEEPSAS=1`, `RENEW=s` | with `DUT=1`: keep the SAs across runs, new ones after RENEW seconds (default 4800) ([Keys and IKE](#keys-and-ike)) |
| `DELAY=s` | with `DUT=1`: seconds the senders wait and the receivers keep running after them (default 15 instead of 2: the two DPDK processes on `avax` take longer to start) |
| `LATENCY=1` | with `DUT=1`: both ends measure the latency of what they receive (`--latency`), one line per end below the DIAG lines ([Latency](results.md#latency)); only with both ends on one node, whose TSC they share |
| `DSTMAC_1=`, `DSTMAC_2=` | destination MAC of the frames of end 1 (`pact`, `esp`) and end 2 (`stoi`, `clear`); default broadcast, which back to back reaches the peer |
| `FIRST=2` | back to back: start end 2 before end 1 |
| `OUT=file` | where the result line is appended (default `~/diag/fcoff.csv`) |

Extra arguments after SIZE go to the MoonGen scripts of both ends, e.g. `--esn`, `--burst 32` or `--nic-pacing 0`; `./build/MoonGen examples/ipsec/ipsec-transceiver.lua -h` in the MoonGen directory on a node lists them all.

## Keys and IKE

Without a switch, the run scripts use fixed test SAs: SA i has SPI 1000 + i and one well-known key, and `--esn` as extra argument adds extended sequence numbers.

With `IKE=1`, `ike/ike-up.sh` negotiates the SAs with strongSwan before the run and writes them to `/root/sas.txt` on the nodes, which the MoonGen scripts read with `--sa-file`. Each tunnel is its own IKEv2 SA with one child SA in tunnel mode, with the proposals of the appliance's standard configuration: AES-256-GCM with extended sequence numbers (ESN) and ECP-256 for the child SAs.

| Script in `ike/` | Purpose |
|---|---|
| `ike-up.sh [TUNNELS]` | start strongSwan on both nodes, negotiate the tunnels, write `/root/sas.txt`, stop strongSwan; `KEEP=1` leaves it running for a peer that holds the SAs itself (kernel, appliance) |
| `ike-down.sh` | stop strongSwan, which deletes the tunnels |
| `ike-setup.sh` | per node: strongSwan configuration, `ROLE=peers` or `gateway` |
| `ike-sa-file.sh` | per node: the negotiated SAs as SA file |

With the appliance, only `avax` negotiates, on its ESP port; the appliance initiates the tunnels itself after `ike-up.sh` has reset its SAs. The appliance sets up about 3 to 5 tunnels per second, so 2048 tunnels take minutes: `KEEPSAS=1` keeps the SAs across runs, and the `esp` end continues their sequence numbers from a file (`--seq-file`), as the appliance would drop numbers it has seen as replays. One negotiation then serves a whole series. New SAs are negotiated when the SA file is missing, holds another number of tunnels or is older than `RENEW` seconds (default 4800, before the appliance renews its child SAs).

### Address plan

The peers side acts as up to 4094 IKE peers, and all tunnels end at the gateway side:

| | Back to back | With the appliance | Outer address | Inner address |
|---|---|---|---|---|
| peer i | `pact` | ESP port of `avax` | 10.0.0.0 + 1 + i | 192.168.0.0 + 1 + i |
| peers-side port | `pact` | ESP port of `avax` | 10.0.16.2/30 | |
| gateway | `stoi` | the appliance | 10.0.16.1/30 | 192.168.16.2 behind it |
| cleartext side | | cleartext port of `avax` | | 192.168.16.2/30, appliance 192.168.16.1/30 |

Outer 10.0.X.Y belongs to inner 192.168.X.Y. The gateway reaches all peers through the peers-side port as its one next hop (`10.0.0.0/20 via 10.0.16.2`).

## Traffic

All generators put the same payload into the (inner) UDP packet, so a receiver can check the traffic of the other kind of generator after a device in between has en- or decrypted it:

| magic `"PLAI"` | send time (with `--latency`, otherwise 0) | sequence number of the flow | flow |
|:---:|:---:|:---:|:---:|
| 4 bytes | 4 bytes | 8 bytes | 2 bytes |

18 bytes, which fill a 60-byte frame. From it, every receiver counts per flow the packets missing end to end and those that arrive late or twice.

Every SIZE argument takes a frame size in bytes (without CRC, at least 60) or `imix`:

| | small | medium | large | mean |
|---|---:|---:|---:|---:|
| cleartext frame | 60 B | 566 B | 1460 B | 345.3 B |
| ESP frame | 114 B | 622 B | 1514 B | 400 B |
| share | 7 | 4 | 1 | |

The 7 : 4 : 1 mix of FD.io CSIT, with 1460 instead of 1514 bytes as the largest frame: the largest cleartext frame whose ESP frame still fits an MTU of 1500 bytes.

## Interop with the Linux kernel

| Script in `interop/` | Direction |
|---|---|
| `kernel-rx.sh SAS [SIZE] [SECS] [KERNEL-KEY]` | `ipsec-gen` on `pact` → the kernel of `stoi` decrypts and counts the UDP datagrams |
| `kernel-tx.sh SAS [PAYLOAD] [COUNT] [KERNEL-KEY]` | the kernel of `stoi` encrypts UDP datagrams → `ipsec-sink` on `pact` |

Both use the fixed test SAs (`ESN=1`: with ESN) or, with `IKE=1`, SAs negotiated by strongSwan. A wrong `KERNEL-KEY` checks that the receiving end rejects every packet. The helpers `kernel-*-setup.sh`, `udp-count.py` and `udp-send.py` run on `stoi`.
