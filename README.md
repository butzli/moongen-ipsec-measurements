# moongen-ipsec-measurements

Scripts that set up the [TUM I8](https://www.net.in.tum.de/) testbed and run IPsec measurements with [MoonGen](https://github.com/butzli/MoonGen): ESP traffic (AES-256-GCM, tunnel mode) at up to line rate, sent and received by MoonGen on two nodes back to back or through an IPsec appliance.

One script sets up the nodes, one call starts a run in one or both directions and prints what each end sent, received and decrypted, and the measurement series search for the highest rate without loss after RFC 9971.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/img/testbed-dark.svg">
  <img src="docs/img/testbed-light.svg" alt="Testbed: coinbase controls pact and stoi (back to back, 200 Gbit/s) and avax by pos and ssh; the two 100 Gbit/s ports of avax are cabled to the IPsec appliance (ESP side and cleartext side); the appliance is reached by ssh" width="100%">
</picture>

Back to back, `pact` and `stoi` each run one MoonGen process. With the appliance, `avax` runs two, one per port: the ESP side and the cleartext side.

## Quick start

On `coinbase`, with an active calendar entry for the nodes, allocate them and set their image:

```bash
pos allocations list                         # free leftover allocations of the nodes: pos allocations free ID
pos allocations allocate pact stoi
pos nodes image pact debian-trixie
pos nodes image stoi debian-trixie
```

Then get the scripts (the directory must be `~/pos-scripts`), set up the nodes and start runs:

```bash
mv ~/pos-scripts ~/pos-scripts-old           # only if ~/pos-scripts already exists
git clone https://github.com/butzli/moongen-ipsec-measurements.git ~/pos-scripts
cd ~/pos-scripts
./setup/testbed-setup.sh setup               # reset pact and stoi, set boot parameters, build MoonGen
./ipsec.sh 4 4 60 8                          # pact -> stoi: 4 SAs, 60-byte frames, 8 s, as fast as possible
./transceiver.sh 12 12 80 10                 # both directions: 12 cores per node, 80 Mpps each way, 10 s
IKE=1 TUNNELS=64 ./transceiver.sh 15 15 90 30    # the same with 64 tunnels negotiated by IKEv2
```

Switches such as `IKE=1` are environment variables in front of the call, arguments such as cores and rate follow it. Every run ends with one line per direction, e.g. `RESULT pact -> stoi: 80.00 Mpps, sent …, received …, lost 0`. Without a rate limit, the first run loses packets, as four cores decrypt less than four cores send. [Reading the results](docs/results.md) explains the rest of the output.

## Where to go next

| I want to … | Page |
|---|---|
| start runs, use IKE or the appliance, and know every switch | [Running](docs/running.md) |
| understand the output: result lines, loss, search logs | [Reading the results](docs/results.md) |
| reproduce a table or figure of the thesis | [Measurement series](docs/thesis.md) |

> [!TIP]
> Every script starts with a header that gives its usage, what it does and its defaults. `sed -n '/^[^#]/q; p' SCRIPT` prints the header.

## Repository layout

```text
setup/              set up the nodes (testbed-setup.sh)
prun.sh             run a script file on a node through pos
ipsec.sh            one run in one direction with ESP: pact -> stoi
cleartext.sh        the same without ESP
transceiver.sh      one run in both directions (transceiver-node.sh: the part for each end)
result-line.sh      the RESULT lines at the end of a run
pmu-rotate.sh       start-up step of the IPsec generator, used by ipsec.sh and transceiver.sh
ike/                key exchange by IKEv2 (strongSwan) instead of the fixed test SAs
interop/            tests against the IPsec implementation of the Linux kernel
ma-messreihen/      the measurement series of the thesis
data/               the values of all tables and figures of the thesis as CSV files
```

## Background

The scripts were written for the master's thesis *Reliable High-Speed Traffic Generation and Validation for Testing IPsec Appliances* (Michael Butz, FernUniversität in Hagen). They need the [MoonGen fork](https://github.com/butzli/MoonGen) with its [libmoon fork](https://github.com/butzli/libmoon), which add the IPsec generator, receiver and transceiver (`examples/ipsec/`); `setup/node-setup-cx7.sh` builds it on every node. The state the thesis refers to carries the tag `ma-final` in all three repositories.
