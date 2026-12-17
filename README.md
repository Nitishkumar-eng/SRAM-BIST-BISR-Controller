# ![SRAM built-in self-test and repair · 512 / 512 single faults repaired](docs/overview.svg)

[![SRAM verification](https://github.com/Nitishkumar-eng/SRAM-BIST-BISR-Controller/actions/workflows/verify.yml/badge.svg)](https://github.com/Nitishkumar-eng/SRAM-BIST-BISR-Controller/actions/workflows/verify.yml) [![MIT](https://img.shields.io/badge/license-MIT-087f70)](LICENSE)

**[Follow a repair when the first spare fails](reports/repair.svg)**  
[Architecture](#architecture) · [Run locally](#reproduce) · [Engineering portfolio](https://github.com/Nitishkumar-eng)

A SystemVerilog controller tests a synchronous SRAM, identifies failing rows, assigns healthy spares and repeats the test through the same address translation used by the host. The default configuration exposes **256 × 32 bits** backed by 258 physical words. Each word represents one independently replaceable row.

**The test destroys memory contents.** Run it before loading firmware or enabling DMA. Reset clears the volatile repair table and blocks the host until a new test passes.

[Controller](rtl/sram_bisr.sv) · [Fault model and scoreboard](tb/test.sv) · [Simulation results](reports/verification.txt) · [Synthesis sweep](reports/synthesis.csv)

## What happens if the first spare is defective?

![Row 2 maps to physical row 17 during verification](reports/repair.svg)

In this 16 × 8 simulation, physical row 2 has a bit stuck low. The first spare, row 16, has a bit stuck high. The raw scan excludes 16 before allocation. At cycle 294 the controller reads logical row 2 through spare 17, checks the response at 295 and writes ones at 296. Host writes and reads subsequently exercise every logical address.

[Cycle trace](reports/trace.csv) · [Waveform renderer](tb/wave.py)

## Architecture

```mermaid
flowchart TD
    H[Host requests] --> T[Address translation]
    F[March sequencer] -->|Logical retest| T
    F -->|Raw address| M[Port selector]
    T --> M
    M --> S[Single-port SRAM]
    S --> C[Read comparator]
    S -->|Host read| H
    C -->|Primary| D[Distinct failing rows]
    C -->|Spare| B[Bad spare bitmap]
    D --> A[Redundancy analysis]
    B --> A
    A -->|Valid bits and row tags| T
    C -->|Retest mismatch| X[Block host access]
```

The first pass scans all physical words with translation bypassed. Each failing primary row enters a bounded list once, even if multiple bits fail on repeated reads. A separate bitmap records defective spares. The allocator processes rows in discovery order and selects the lowest free healthy spare. All spares can replace any primary row, so capacity depends only on the number of distinct failing rows and healthy spares.

The second pass scans the logical range through the candidate map. A mismatch on even the last read fails the run. Insufficient redundancy ends the run before retest. Unused defective spares can coexist with a passing logical memory.

### March C− sequence

| Element | Direction | Operations per address |
| --- | --- | --- |
| 0 | Up | Write zeros |
| 1 | Up | Read zeros, write ones |
| 2 | Up | Read ones, write zeros |
| 3 | Down | Read zeros, write ones |
| 4 | Down | Read ones, write zeros |
| 5 | Up | Read zeros |

Each element finishes across the entire range before the next begins. Each pass performs ten memory operations per word. Five reads each require an extra compare cycle. For N logical rows, S physical spares and R allocated replacements, a completed two-pass run takes **15 × (2N + S) + R + 2 clocks** from the accepted start edge to done. The default clean simulation takes 7,712 clocks. One repair takes 7,713. A passing test leaves the logical memory zeroed.

### Integration contract

| Interface | Behavior |
| --- | --- |
| Parameters | AW address bits, DW data bits, SPARES physical replacements. Use positive widths, AW from 1 to 30 and 1 through 2^AW spares. |
| clk, rst, start | Rising edge, synchronous active-high reset. Pulse start for one idle clock. Start overrides host requests and is ignored while busy. A new test discards the old map. |
| busy, done, passed, ready | Done pulses for one clock. Passed holds until restart or reset. Host transfers require req and ready together. |
| req, wr, addr, wdata | One logical access per accepted clock. Set wr for writes. For reads, sample rdata when rvalid is asserted after the accepting edge. |
| en, we, phys, din, dout | External single-port physical SRAM. Capture enabled commands on the rising edge. Return read data during the following cycle for comparison at the next edge. No stalls. |
| detected, first_addr, first_mask | Sticky first mismatch and XOR bit mask. Address is physical in the raw pass and logical if the first failure occurs only during retest. |
| bad_spare, mapped, tags | Bit i refers to physical row N+i. A mapped slot holds its logical row in tags[i*AW +: AW]. Treat the table as usable only after a pass. |
| overflow, verify_fail | Insufficient healthy spares or failed logical retest. Both outcomes keep ready low. |

## Verification

The independent operation checker derives address, order, write direction and write value from the transaction index. A physical SRAM model injects faults downstream of translation. After every successful run the bench writes all logical words before reading them back, checking both addresses and data.

| 16 × 8 array with two spares | Observed result |
| --- | --- |
| Stuck-at-0 and stuck-at-1 | 288 single faults detected |
| Blocked rising and falling transitions | 288 single faults detected |
| Primary cells across those four classes | 512 of 512 repaired and host-checked |
| Spare cells across those four classes | 64 of 64 excluded |
| Two distinct primary rows | All 120 unordered row pairs repaired with one fixed fault pattern per pair |
| Directed cases | Clean boot, same-row faults, bad first spare, two exhaustion paths, final-read corruption, coupling, alias and clean restart |

The **705 completed runs** include the four single-fault sweeps, row pairs and nine directed cases. An additional reset interrupts a partial scan. The coupling example toggles bit 0 of row 3 on a rising transition in row 2. The alias example redirects physical row 1 to row 0. Three more geometries each run clean and last-row repair tests. The scoreboard also drives competing host traffic and a start pulse during the scan.

## Controller cost

| Spare rows | Generic cells | Flip-flops | Multiplexers |
| ---: | ---: | ---: | ---: |
| 1 | 533 | 83 | 103 |
| 2 | 640 | 103 | 121 |
| 4 | 850 | 141 | 157 |

[The sweep](tb/synth.py) fixes the logical geometry at 256 × 32 and varies the spare count with Yosys 0.52, explicit parameter elaboration and generic synthesis with ABC disabled. Increasing capacity from one to four replacements adds 317 generic cells. These counts exclude the SRAM and spare bitcells. They cannot predict mapped area, clock frequency, power or manufacturing yield.

## Reproduce

Run from the repository root with GNU Make, Python 3, Icarus Verilog 12 and Yosys 0.52. The [workflow](.github/workflows/verify.yml) pins Debian's Yosys package for the synthesis comparison.

```sh
make test
make synth
make check
python3 -m pip install verilator==5.48.0
make lint
```

The test emits build/repair.vcd for GTKWave, build/trace.csv and build/repair.svg. Synthesis writes one log per spare count. The check target reruns simulation and synthesis and compares four generated files against reports/. Tool changes can affect generic cell counts.

## Scope

This is a digital simulation and synthesis study. The repair table uses volatile registers. Physical fuse programming, macro-specific row grouping, column repair, retention tests and at-speed characterization remain outside this implementation. Uniform backgrounds do not cover every intra-word coupling mechanism. The directed alias and coupling cases demonstrate specific behaviors only.

The [scan and ATPG project](https://github.com/Nitishkumar-eng/DFT-Scan-ATPG-Fault-Simulator) targets logic faults. The [SECDED controller](https://github.com/Nitishkumar-eng/SECDED-ECC-Memory-Controller) handles runtime errors and patrol scrubbing. A system combining these techniques would perform destructive repair first, then initialize ECC codewords before enabling normal traffic.
