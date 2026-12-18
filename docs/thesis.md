# Measurement series

[← README](../README.md) · [Running](running.md) · [Reading the results](results.md) · **Measurement series**

The scripts in `ma-messreihen/` reproduce the tables, figures and values in the text of the thesis. Numbers refer to the submitted version.

**On this page:** [Overview](#overview) · [The loss search](#the-loss-search) · [Back to back](#back-to-back) · [With the appliance](#with-the-appliance) · [Data](#data)

## Overview

| Thesis | Section | Call |
|---|---|---|
| Table 3 | 7.1.1 | `tab-interop.sh` |
| Table 4 | 7.1.2 | `tab-sa-queue-distribution.sh` |
| Table 5 | 7.1.3 | `tab-receiver-loss.sh "512 4096"`, then with `"--ramp 0"` |
| values in the text | 7.1.3 | `tab-rx-descs.sh` |
| Table 6, Figure 10a | 7.1.4 | `tab-cleartext-send-rate.sh` |
| Table 7, Figure 10 | 7.1.5 | `tab-esp-send-rate.sh` |
| Table 8 | 7.1.5 | `tab-rx-path.sh LABEL ["SINK-ARGS"]`, once per column |
| Table 10, Figure 11 | 7.1.6 | `tab-loss-by-rate.sh table`, then `recheck` |
| values in the text | 7.1.6 | `tab-pacing-group.sh` |
| Table 11, Figure 13 | 7.2.2 | `tab-replay-window.sh` |
| Table 12, Figure 14 | 7.2.3 | `tab-loss-by-rate.sh table-dut`, then `tab-dut-goal-1e-3.sh goal`, `up`, `pdr`; evaluated by `eval-dut-goals.py --csv` |
| Figure 15 | 7.2.4 | `tab-latency.sh`; evaluated by `eval-latency.py` |
| values in the text | 7.2.4 | `LOOP=1 CLEARTEXT=both tab-latency.sh` (without the appliance) |
| Figure 16 | 7.2.5 | `tab-burst-tolerance.sh bursts`, then `groups` |

All of them run on `coinbase` after `./setup/testbed-setup.sh setup` (Section 7.2: `setup avax`), called as `~/pos-scripts/ma-messreihen/SCRIPT`; they change to `~/pos-scripts` themselves. Each prints its table or its CSV lines on stdout; `RAW=file` keeps the full output of all runs.

> [!NOTE]
> A full table takes hours: `tab-loss-by-rate.sh table` about 10 to 12 h, `recheck` about 3 h. Start long series detached (`nohup … &` or `tmux`), so that they survive the end of the SSH session.

## The loss search

`tab-loss-by-rate.sh` finds the highest rate per direction at which the measurement chain loses nothing, with the method of RFC 9971 (MLRsearch): three search goals are evaluated on the same trials of 60 s.

| Goal | Loss ratio | Duration sum | Exceed ratio | |
|---|---|---|---|---|
| RFC2544 | 0 | 60 s | 0 | no loss in one trial |
| NDR | 0 | 120 s | 0.5 | no loss in at least half of the trial time |
| PDR | 1e-6 | 600 s | 0.2 | at most 20 % of at least ten trials above 1e-6 |

RFC2544 and NDR are the example goals of RFC 9971, Appendix C.1; PDR is the operating point of the thesis. The search repeats trials at a rate until each open goal has an upper or lower bound there, then goes down by `STEP` (default 1 Mpps); [Reading the results](results.md#a-search-log) shows its log.

| Call | What it does |
|---|---|
| `tab-loss-by-rate.sh TXCORES RXCORES START [ARGS]` | one search from START Mpps down; `IKE=1`, `CLEARTEXT=`, `DUT=1` and `SIZE=` apply as for `transceiver.sh` |
| `TRIALS=10 tab-loss-by-rate.sh …` | ten trials at START instead of a search, with the number of low-loss trials per goal |
| `GOALS="2" tab-loss-by-rate.sh …` | only these goals (indices into RFC2544 NDR PDR) |
| `tab-loss-by-rate.sh combine LOG…` | the trials of several searches of one configuration summed per rate and classified the same way; `CSV=file` writes one line per trial (Figure 11) |
| `tab-loss-by-rate.sh table` | all rows of Table 10 in order, each a search from its start rate, logs in `~/diag/table10/` |
| `tab-loss-by-rate.sh recheck` | the rows whose limit the senders set, again with the reached rates checked, logs in `~/diag/recheck/` |
| `tab-loss-by-rate.sh table-dut` | the searches with the appliance (Table 12), logs in `~/diag/dut-table/` |

```bash
tab-loss-by-rate.sh 12 12 92                          # ESP with the fixed test SAs, from 92 Mpps
CLEARTEXT=both tab-loss-by-rate.sh 12 12 96           # cleartext
IKE=1 TUNNELS=1024 tab-loss-by-rate.sh 15 15 102      # 1024 tunnels negotiated by IKE
```

## Back to back

<details>
<summary><b>Table 4:</b> SAs per receive queue, <code>tab-sa-queue-distribution.sh</code></summary>

How the SAs are spread over the receive queues by RSS and by one flow rule per SPI. The sender is held at a fixed rate per SA (7 Mpps, 3 Mpps with 16 SAs), so that both assignments get the same load.

</details>

<details>
<summary><b>Section 7.1.6:</b> pacing group, <code>tab-pacing-group.sh [RATE] [SECS] [ROUNDS] ["GROUPS"]</code></summary>

Loss with `--pacing-group` 1, 2 and 4 (only every g-th packet carries a send time for the NIC), ESP and cleartext, 15 cores per node at 95 Mpps. The rounds alternate the values, so that a drift over time does not fall on one of them.

</details>

<details>
<summary><b>Table 5:</b> receiver loss, <code>tab-receiver-loss.sh "RINGS" ["GEN-ARGS"]</code></summary>

Packets lost in the receiver with and without three measures: reserved cores, 4,096 instead of 512 receive descriptors, and the gradual start of the generators. The script prints the state of the nodes first and measures the state they are in:

```bash
tab-receiver-loss.sh "512 4096"                # with reserved cores (standard setup)
tab-receiver-loss.sh "512 4096" "--ramp 0"     # the same, generators at the full rate from the start
```

For the rows without reserved cores, the header of the script gives the `pos` commands that remove the boot parameters; afterwards, run `./setup/testbed-setup.sh setup` again.

</details>

<details>
<summary><b>Section 7.1.3:</b> receive descriptors, <code>tab-rx-descs.sh ["IPSEC-CORES"] [RUNS]</code></summary>

The rate `stoi` takes at full load with 512 and with 4,096 descriptors per receive queue, alternating.

</details>

<details>
<summary><b>Table 8:</b> receive configuration, <code>tab-rx-path.sh LABEL ["SINK-ARGS"]</code></summary>

The rate at which `stoi` decrypts with 8, 16 and 30 SAs, once per column of the table (LABEL is free text for the output):

| Column | MoonGen build | Call |
|---|---|---|
| libmoon default | libmoon at its state before commit `eaa4714` (MTU 9000, scattered RX), rebuilt | `tab-rx-path.sh default "--offloads"` |
| MTU 1500, no scattered RX | the fork as it is | `tab-rx-path.sh mtu1500 "--offloads"` |
| and receive offloads off | the fork as it is | `tab-rx-path.sh offloads-off` |

</details>

<details>
<summary><b>Table 3:</b> interop with the Linux kernel, <code>tab-interop.sh</code></summary>

Generator and receiver against the kernel of `stoi`, each direction with the fixed test SAs without and with ESN and with SAs negotiated by IKE, at 60 and 1400 bytes, and once with a wrong key, which the receiving end must reject (scripts in `interop/`, see [Running](running.md#interop-with-the-linux-kernel)).

</details>

<details>
<summary><b>Tables 6 and 7, Figure 10:</b> send rates, <code>tab-cleartext-send-rate.sh</code>, <code>tab-esp-send-rate.sh</code></summary>

The send rate of the cleartext and of the IPsec generator without a rate limit, by number of cores and frame size; the output is in the format of the CSV files of the thesis. With `imix:1,2,4,8,12,15,16,24,30` as argument, the IMIX values in the text and the IMIX marks of Figure 10b.

</details>

<details>
<summary><b>Table 10, Figure 11:</b> operating point, <code>tab-loss-by-rate.sh table</code></summary>

The searches of [the loss search](#the-loss-search) for cleartext and ESP by number of cores and number of tunnels, then ten trials each at the operating point and with the IMIX at line rate. `recheck` repeats the rows whose limit the senders set, with their reached rates checked. Rows that combine several searches come from `combine`.

</details>

## With the appliance

These need `avax` set up, the SSH master connection `~/.ssh/dut.sock` to the appliance, and for `tab-dut-goal-1e-3.sh` and `tab-latency.sh` sub-NUMA clustering off in the BIOS of `avax` (Appendix A.3.3 of the thesis). They read the MACs of the appliance ports themselves.

<details>
<summary><b>Table 11, Figure 13:</b> anti-replay window, <code>tab-replay-window.sh ["D …"]</code></summary>

The size W of the anti-replay window of the appliance, from two runs per probe: run A jumps D sequence numbers ahead, run B goes back and sends the skipped numbers, of which the appliance accepts only those inside its window. W follows from the loss of run B; probes with different D must give the same W. The header of the script derives the formula.

</details>

<details>
<summary><b>Table 12, Figure 14:</b> throughput, <code>tab-dut-goal-1e-3.sh goal|up|pdr|fine|top</code></summary>

Besides the searches of `tab-loss-by-rate.sh table-dut`, a loss-tolerant goal: at most 10^-3 of the packets lost (99.9 % forwarded), and the PDR at single rates. Each rate gets 10 valid trials of 60 s and holds if at most 2 of them are above the loss ratio. `goal` steps down from just below the line rate, `up` and `pdr` add the rates the searches left open, `fine` and `top` refine in steps of 0.1 % of the line rate. Logs in `~/diag/dut-goal-1e-3/`.

The table itself comes from `eval-dut-goals.py`: it combines all logs of a row (the searches and the single rates), leaves out invalid trials, and classifies every rate for each goal as the search does. Run it with `python3 -I eval-dut-goals.py --csv` in the directory that holds the logs; the header of the script lists which logs belong to which row.

</details>

<details>
<summary><b>Figure 15:</b> latency, <code>[TRIALS=3] [SECS=60] [LOADS="1 10 50 90 99"] tab-latency.sh [ROW…]</code></summary>

Latency of both directions through the appliance (`transceiver.sh` with `LATENCY=1`, [Latency](results.md#latency)) per frame size and number of tunnels, at the loads LOADS in percent of the ESP-side line rate and at the PDR of the row from Table 12 (the latency at the throughput, as in RFC 2544). Each of the TRIALS rounds runs all loads of a row in ascending order. One run takes about 2 min, all six rows with the defaults about 3.5 h; rows can be named, e.g. `tab-latency.sh t12-60 t12-1460`. Logs and `latency.csv` (one line per run and direction) in `~/diag/dut-latency/`.

The figure comes from `eval-latency.py`: per row, load and direction the median of the trials of each percentile. Run it with `python3 -I eval-latency.py > fig-dut-latency.csv` in the directory that holds the logs (`day-2026-11-24/dut-latency/latency.csv`).

Without the appliance, the latency of the chain itself: the two ports of `avax` connected by a cable, `LOOP=1 CLEARTEXT=both TRIALS=1 tab-latency.sh` (both ends cleartext, the same pacing groups) and for comparison `LOOP=1 TRIALS=1 tab-latency.sh` (both ends ESP with the fixed test SAs). No SSH master and no appliance needed; logs as `loopclear-NAME` and `loop-NAME`, CSV `latency-loopclear.csv` and `latency-loop.csv`.

</details>

<details>
<summary><b>Figure 16:</b> burst tolerance, <code>tab-burst-tolerance.sh bursts|groups</code></summary>

`bursts`: one core sends bursts of N frames of 1460 bytes back to back at a low mean rate; the largest N without loss gives the depth of the transmit buffer of the appliance's ESP port. `groups`: what the pacing group of the cleartext end costs in normal operation.

</details>

## Data

`data/` holds the values of all tables and figures as CSV files; the thesis reads its tables and figures from them. The files come from the output of the scripts, combined by hand where a table draws on several runs.

| File | Thesis | From |
|---|---|---|
| [`tab-sa-queue-distribution.csv`](../data/tab-sa-queue-distribution.csv) | Table 4 | `tab-sa-queue-distribution.sh` |
| [`tab-pacing-group.csv`](../data/tab-pacing-group.csv) | values in the text, 7.1.6 | `tab-pacing-group.sh` |
| [`tab-receiver-loss.csv`](../data/tab-receiver-loss.csv) | Table 5 | `tab-receiver-loss.sh` |
| [`tab-rx-descs.csv`](../data/tab-rx-descs.csv) | values in the text, 7.1.3 | `tab-rx-descs.sh` |
| [`tab-rx-path.csv`](../data/tab-rx-path.csv) | Table 8 | `tab-rx-path.sh` |
| [`tab-interop.csv`](../data/tab-interop.csv) | Table 3 | `tab-interop.sh` |
| [`tab-cleartext-send-rate.csv`](../data/tab-cleartext-send-rate.csv) | Table 6, Figure 10a | `tab-cleartext-send-rate.sh` |
| [`tab-esp-send-rate.csv`](../data/tab-esp-send-rate.csv) | Table 7, Figure 10 | `tab-esp-send-rate.sh` |
| [`fig-send-rate-imix.csv`](../data/fig-send-rate-imix.csv) | Figure 10b, IMIX marks | `tab-esp-send-rate.sh imix:…` |
| [`tab-loss-by-rate.csv`](../data/tab-loss-by-rate.csv) | Table 10 | `tab-loss-by-rate.sh`, rows combined with `combine` |
| [`fig-loss-steps.csv`](../data/fig-loss-steps.csv) | Figure 11 | `CSV=file tab-loss-by-rate.sh combine …` |
| [`tab-dut-replay-window.csv`](../data/tab-dut-replay-window.csv) | the probes behind Table 11 | `tab-replay-window.sh` |
| [`tab-dut-replay-window-probes.csv`](../data/tab-dut-replay-window-probes.csv) | Table 11 | derived from `tab-dut-replay-window.csv` |
| [`tab-dut-goals.csv`](../data/tab-dut-goals.csv) | Table 12, Figure 14 | `eval-dut-goals.py --csv` |
| [`tab-dut-goal-rates.csv`](../data/tab-dut-goal-rates.csv) | single rates behind Table 12 | `tab-dut-goal-1e-3.sh` |
| [`fig-dut-latency.csv`](../data/fig-dut-latency.csv) | Figure 15 | `eval-latency.py` from `tab-latency.sh` |
| [`fig-dut-latency-runs.csv`](../data/fig-dut-latency-runs.csv) | the runs behind Figure 15, values in the text, 7.2.4 and 8.2 | `latency.csv` of `tab-latency.sh` |
| [`tab-loop-latency.csv`](../data/tab-loop-latency.csv) | values in the text, 7.2.4 (without the appliance) | `latency-loopclear.csv` of `LOOP=1 CLEARTEXT=both tab-latency.sh` |
| [`tab-loop-latency-esp.csv`](../data/tab-loop-latency-esp.csv) | values in the text, 7.2.4 (ESP loop for comparison) | `latency-loop.csv` of `LOOP=1 tab-latency.sh` |
| [`tab-dut-cpu.csv`](../data/tab-dut-cpu.csv) | values in the text, 7.2.5 | `vmstat` recording of `tab-dut-goal-1e-3.sh goal` |
| [`tab-dut-buffer.csv`](../data/tab-dut-buffer.csv), [`tab-dut-bursts.csv`](../data/tab-dut-bursts.csv) | Figure 16 | `tab-burst-tolerance.sh bursts` |
| [`tab-dut-pacing-groups.csv`](../data/tab-dut-pacing-groups.csv) | values in the text, 7.2.5 | `tab-burst-tolerance.sh groups` |
