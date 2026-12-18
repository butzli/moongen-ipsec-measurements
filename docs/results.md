# Reading the results

[← README](../README.md) · [Running](running.md) · **Reading the results** · [Measurement series](thesis.md)

**On this page:** [The result line](#the-result-line) · [Loss per end](#loss-per-end) · [A trial line](#a-trial-line) · [Latency](#latency) · [A search log](#a-search-log) · [Where results go](#where-results-go)

## The result line

`transceiver.sh` prints one line per run and appends it to `~/diag/fcoff.csv`. This one is a run of 30 s at 50 Mpps per direction with the IMIX, 15 transmit and 15 receive cores per node and SAs negotiated by IKE (wrapped here; in the output it is one line):

```text
04:00:00 T=15 R=15 req=50 secs=30 size=imix  --sa-file /root/sas.txt first=pact
 | pact sent=1524860864 rate=50.00 recv=1524864512 ok=1524864512 auth=0 miss=0 drop=0 warn=0 err=0
        txphy=1524860881 rxphy=1524864529 fc=offoff nz= pmiss=0 plate=0
 | stoi sent=1524864512 rate=50.00 recv=1524860864 ok=1524860864 auth=0 miss=0 drop=0 warn=0 err=0
        txphy=1524864529 rxphy=1524860881 fc=offoff nz= pmiss=0 plate=0
```

The first part repeats the settings: cores per node, requested rate per direction (Mpps), seconds at the full rate, frame size, extra arguments and which end was started first. Then one block per end, with the counters of its MoonGen process and of its NIC port:

| Field | Meaning | Source |
|---|---|---|
| `sent` | packets this end sent | MoonGen |
| `rate` | rate its senders reached, in Mpps | MoonGen |
| `recv` | packets it received | MoonGen |
| `ok` | packets it decrypted and authenticated; cleartext: received with the generator payload | MoonGen |
| `auth` | packets that failed the ICV check | MoonGen |
| `miss` | ESP sequence numbers missing between the first and the last one received, per SA | MoonGen |
| `drop` | packets dropped because a receive queue was full | NIC, DPDK `imissed` |
| `warn` | rate warnings: a transmit core reached less than 99 % of its share of the rate | MoonGen log |
| `err` | error lines in the MoonGen log | MoonGen log |
| `txphy`, `rxphy` | frames the port sent and received during the run, kernel frames (ARP, IKE) included | NIC |
| `fc` | Ethernet flow control of the port, RX and TX: `offoff` = off | `ethtool -a` |
| `nz` | NIC counters of discards, drops and errors that changed during the run, as `name=change,…`; empty = none | NIC |
| `pmiss` | payload sequence numbers missing end to end, per flow | MoonGen, payload |
| `plate` | payload sequence numbers from the past: reordered or duplicated packets | MoonGen, payload |

> [!TIP]
> `txphy` is a little higher than `sent` (here by 17 frames): the kernel driver of the port shares it with MoonGen and sends its own frames, e.g. ARP replies.

The run ends with one `RESULT` line per direction, also printed by `ipsec.sh` and `cleartext.sh`: the rate reached, the packets sent, received (with ESP: decrypted and authenticated) and lost. In the diagnosis lines before it, `n/a` means that the log holds no value.

> [!NOTE]
> `[WARN] RETA table not set: Operation not supported` is harmless: flow rules distribute the packets to the receive queues instead. Without a rate limit (`-r`), the generator sends more than the same number of receive cores can decrypt, so a loss is expected then.

## Loss per end

The loss on an end is what the other end sent minus what this end decrypted:

```text
lost on stoi = sent of pact − ok of stoi = 1524860864 − 1524860864 = 0
lost on pact = sent of stoi − ok of pact = 1524864512 − 1524864512 = 0
```

This counts every packet that went missing, wherever: on the link, in the receive buffer of the NIC (which DPDK's `imissed` does not show), in a full receive queue, or in the decryption. To tell where a loss happened, `trial-loss-by-rate.sh` subtracts what the counters explain:

```text
unaccounted = lost − drop − NIC buffer discards − (txphy of the sender − rxphy of the receiver)
```

With `unaccounted` near 0, the counters explain the loss. Otherwise the packets went missing where no counter of the link or the receiving NIC sees them: in a device in between, or they arrived but were not decrypted (`auth`, replays). With the appliance, both ends are ports of one NIC whose discard counter covers both, so the unaccounted loss is given for both ends together.

`pmiss` and `plate` check the same traffic end to end by its payload: a duplicate would raise `ok` and hide a lost packet in `sent − ok`, but shows up in `plate`.

## A trial line

`trial-loss-by-rate.sh` runs `transceiver.sh` once per rate and prints the loss of each end:

```text
bidi 15/15 60s 60B  requested 102 Mpps: achieved 102.00 / 102.00 Mpps, sent 6170592256 / 6170587392, lost on pact 0, lost on stoi 0, rate warnings 0 / 0, unaccounted 0 / 0
```

The values after `achieved`, `sent`, `rate warnings` and `unaccounted` are given for both ends, in the order of the names after `lost on`. With the appliance, the ends are called `esp` and `clear`, and the line ends with the frame counters of the appliance that changed during the run (with `LATENCY=1` followed by `latency: esp n=… | clear n=…`, see below).

## Latency

With `LATENCY=1` (only with the appliance), every packet carries the time at which the NIC sends it, and the receiving end subtracts it from the time of its receive call. Both ends run on `avax` and read the same TSC, so no clock synchronisation is needed. `transceiver.sh` prints one line per end below the DIAG lines:

```text
   esp lat: n=1079400000 min=… p1=… p50=… p90=… p99=… p999=… max=… mean=… ipdv=… untimed=600000 neg=0 (us)
   clear lat: n=…
```

The `esp` end receives what the appliance encrypted, the `clear` end what it decrypted. All times are in microseconds and cover both NIC ports, both links and the appliance.

| Field | Meaning |
|---|---|
| `n` | packets with a send time, in the statistics |
| `min`, `p1` … `p999`, `max` | smallest value, percentiles 1, 50, 90, 99 and 99.9, largest value; the percentiles from a histogram with 0.1 % resolution (about 10 ns at 10 µs) |
| `mean` | mean latency |
| `ipdv` | mean difference between consecutive packets of one flow (RFC 3393), a measure of jitter |
| `untimed` | packets without a send time: those the peer sent during its ramp at the start, which are left out on purpose |
| `neg` | negative values: sender and receiver do not share the TSC; must be 0 |

## A search log

`tab-loss-by-rate.sh` searches for the highest rate without loss: it runs trials at a rate, classifies each trial for every search goal, and goes down in steps until each goal has its result. Its log (`~/diag/steps-TXCORES.log`):

```text
== 18:47:47 bidi 9/9 cleartext=both  from 84 Mpps, trials of 60 s, RFC2544 (…), NDR (…), PDR (loss ratio 1e-6, duration sum 600 s, exceed ratio 0.2)
18:48:57 84 Mpps trial 1: lost on pact 501593, lost on stoi 0, loss ratio 0.000107, rate warnings 7 / 7, unaccounted 0 / 0, RFC2544 high, NDR high, PDR high
18:51:17 84 Mpps: PDR upper bound (0 s low loss, 180 s high loss)
18:52:27 83 Mpps trial 1: …
…
== 19:29:44 RESULT bidi 9/9: PDR 76 Mpps (upper bound 77), NDR 77 Mpps (upper bound 78), RFC2544 76 Mpps (upper bound 77)
```

| Line | Meaning |
|---|---|
| `== … from 84 Mpps …` | start of a search: configuration, start rate, the search goals |
| `… trial N: …` | one trial: loss per end, loss ratio of the worse direction, then per goal `low` or `high` (loss) |
| `… Mpps: GOAL upper bound` / `lower bound` | the rate is decided for that goal, with the trial time that was low and high loss |
| `== … RESULT …` | the result: per goal the highest rate that holds, and the lowest one above it that fails |

A trial counts as low loss for a goal only if the senders reached at least 99.9 % of the requested rate without a rate warning, the counters account for the loss, and the loss ratio is at most that of the goal. The search goals and the rules come from RFC 9971 (MLRsearch); [Measurement series](thesis.md#the-loss-search) lists them.

## Where results go

| Output | Default |
|---|---|
| result lines of `transceiver.sh` | `~/diag/fcoff.csv` (`OUT=`) |
| full output of all runs of a series | the file given by `RAW=` |
| trials and results of a search | `~/diag/steps-TXCORES.log` (`LOG=`) |
| series that run several searches | a directory below `~/diag/`, named in the header of the script |
| tables | stdout, as aligned text or as CSV lines |
