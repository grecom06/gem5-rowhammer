# Memory Band-Aid on HammerSim: Project README
# Kodiak

EECS 573 project. We implement and stress-test **Memory Band-Aid (MBA)**, a per-bank DRAM activation rate limiter (token bucket), inside **HammerSim**, a RowHammer-enabled gem5 fork.

- **Repo:** https://github.com/grecom06/gem5-rowhammer
- **Branches:** `mem_band_aid` (main work), `mem_band_aid_baseline_testing` (test suite and results)
- **Simulator:** `build/X86/gem5.opt` (build steps in `RUNBOOK.md`)

> All results come from simulation. HammerSim's bitflips are probabilistic, so "0 flips" means "no flip occurred in the model", not "real DRAM is safe". See Limitations.

## Where to find things

| What | Where |
|---|---|
| Attack driver and command-line flags | `configs/dram/rowhammer/TrafficGen/hammer.py` |
| DRAM / limiter parameters (Python side) | `src/mem/DRAMInterface.py` |
| Limiter and RowHammer model (C++) | `src/mem/dram_interface.cc` |
| Device (weak-cell) maps | `util/hammersim/` |
| Budget sweep script (5 reps, 4 budgets) | `sweep_budget.py` -> `m5out/sweep/results.csv` |
| **Full experiment suite script** | `run_experiments.sh` |
| Suite raw output (per experiment) | `m5out/suite/<experiment>/summary.json` and `m5out/suite/<experiment>.log` |
| Suite results table | `m5out/suite/results.csv` |
| Exact command for every suite run | `m5out/suite/commands.log` |
| Small result files for GitHub | `TEST_CASES/suite/` (summary.json per experiment, results.csv, commands.log) |
| Original main experiment | `TEST_CASES/Memory_Bandaid_OFF/`, `TEST_CASES/Memory_Bandaid_ON/` (and `TEST_CASES/ds/`, an earlier two-victim default-map run) |
| Testing guide | `TESTING-GUIDE.md` (if present) |

`build/` and `m5out/` are not committed (too large).

## How to reproduce

```bash
cd ~/EECS573/gem5-rowhammer
git switch mem_band_aid_baseline_testing
./build/X86/gem5.opt --help | head          # confirm the build works

# main attack configuration
ATTACK="--victims 50 --pattern double --period-min 1000000 --period-max 1300000 --device-map util/hammersim/row_experiment_vendor_b/dimm0.bank-4.json"

# MBA off
./build/X86/gem5.opt -d m5out/mba-off configs/dram/rowhammer/TrafficGen/hammer.py $ATTACK
# MBA on, budget 20000
./build/X86/gem5.opt -d m5out/mba-on configs/dram/rowhammer/TrafficGen/hammer.py $ATTACK --rl-budget 20000

# everything (about 44 runs; use nohup so SSH drops do not kill it)
chmod +x run_experiments.sh
nohup ./run_experiments.sh > suite_run.log 2>&1 &
```

`run_experiments.sh` skips experiments that already have a `summary.json`, so it is safe to re-run. Use a fresh `-d` directory for every manual run.

Notes:
- Limiter flags: `--rl-budget` (enables MBA), `--rl-window`, `--rl-scope {requestor,domain}`, `--rl-count {acts,accesses}`, `--rl-mode {per_bank,global}`, `--rl-burst`, `--rl-throttle`.
- `--rl-window` takes a time string such as `8ms` or `64ms`, not a raw tick count.
- Attack patterns: `double`, `single`, `half-double`, `many-sided`.
- Do not use `--victim-reader` in bitflip experiments.
- Switching branches can revert the HDF5 build patch; see `RUNBOOK.md`.

## Setup used

Victim row 50, aggressors rows 49 and 51, bank 4, DDR4-2400, vendor B bank-4 device map, aggressor period 1,000,000 to 1,300,000 ticks, default flip threshold. MBA defaults: per-bank, count acts, scope requestor, window 64 ms, burst 16. By default the limiter throttles only requestors whose names contain "aggressor".

## Current results

All numbers are from `m5out/suite/results.csv` unless noted.

### Core result: MBA stops the double-sided attack

| Run | Bitflips | Max row ACTs in window | Denials |
|---|---:|---:|---:|
| MBA off (3 runs) | 28, 28, 27 | 53,730 | 0 |
| MBA on, budget 20,000 (3 runs) | 0, 0, 0 | 19,999 | 625,579 |

An earlier run of the main experiment gave 33 flips with MBA off and 0 with MBA on. The activation and denial statistics are identical across repetitions, so repeated runs are not independent samples for those. Only the flip count varies slightly.

### Budget sweep (single run each, default threshold)

| Budget | Bitflips | Denials | Avg read latency (ns) |
|---:|---:|---:|---:|
| off | 28 | 0 | ~74 |
| 2,000 | 0 | 7,630,165 | ~42,640 |
| 5,000 | 0 | 2,815,297 | ~5,302 |
| 10,000 | 0 | 1,353,076 | ~2,154 |
| 20,000 | 0 | 625,579 | ~693 |
| 30,000 | 0 | 259,935 | ~167 |
| 40,000 | 0 | 134,142 | ~113 |
| 45,000 | 0 | 97,778 | ~107 |
| 50,000 | 0 | 57,812 | ~113 |
| 53,000 | 27 | 17,977 | ~93 |

Protection holds up to a budget of 50,000 and breaks at 53,000, so the default flip threshold lies between those two budgets. Tighter budgets protect equally but throttle the attacker much harder. (Latency values converted from the `avgReadLatency` column, which is in picoseconds; attacker-side latency, not normal-workload overhead.)

### Falling flip threshold (budget fixed at 6,000)

| Threshold | Bitflips |
|---:|---:|
| 3,000 | 42 |
| 5,000 | 37 |
| 7,000 | 0 |
| 9,000 | 0 |
| 12,000 | 0 |

Rule observed: **the budget must stay below the flip threshold**. A fixed budget stops being safe once thresholds fall below it.

### Configuration bypasses

| Test | Result |
|---|---|
| Window 64 ms | 0 flips (same as baseline) |
| Window 8 ms | 29 flips, 0 denials, max ACTs reads 6,754 |
| Window 1 ms | 31 flips, 0 denials, max ACTs reads 857 |
| Scope requestor / domain | Both 0 flips; domain halves max ACTs (10,000) and denials rise (1.56M) |
| Count acts / accesses | Both 0 flips; accesses mode has ~10.4M denials and far higher read latency |
| Mode per_bank / global | Identical (only one bank attacked) |

A short window never lets the budget bind, so the limiter does nothing while flips still occur. The window metric `maxRowActsInWindow` shares the limiter's window, so it reads low even though flips happen.

### Other attack patterns and timing

| Run | Off | On (budget 20,000) |
|---|---:|---:|
| Many-sided | 112 flips | 0 |
| Multi-victim (rows 50, 200) | 38 flips | 0 |
| Fast timing | 42 flips | 0 |
| Single-sided | 0 | 0 |
| Half-double | 0 | 0 |
| Slow timing | 0 | 0 |

Single-sided, half-double, and slow timing produced **no flips even with the limiter off**, so those runs do not show that MBA helps. They need a configuration where the unprotected attack succeeds (for example higher single-sided or half-double flip probability).

## Known gaps and caveats

- **Victim latency / DoS (paper A9, ~120x) not reproduced in this suite.** The suite records average read latency only. Use the method in `sweep_budget.py` (`victimLat_ns`) before quoting latency slowdowns.
- **Multi-requestor split (paper A2, 54 flips) is not in this suite.** The multi-victim runs test two victims, not one row split across requestors.
- **Normal-workload performance overhead** is not measured.
- Results use one bank, one weak-cell map, one victim region, and the default threshold unless stated. The paper's runs use different settings (for example threshold 8,000, budget 4,500), so numbers are not directly comparable.
- HammerSim does not model RowPress-style flips, and it tracks memory at the logical bank / cache-line level rather than real multi-chip rows.
- Attacks come from gem5 traffic generators that send requests to the memory controller, not from real CPUs, caches, or an OS.
- The limiter is idealized: the controller already knows which requestors are untrusted.

## Next steps

1. Run budgets 51,000 and 52,000 to pin down the exact breaking point.
2. Rerun single-sided and half-double with a higher flip probability so the unprotected runs flip.
3. Measure victim latency properly and re-check the DoS and accesses-mode slowdowns.
4. Add a multi-requestor-split test and a normal-workload overhead run.
5. Read `src/mem/dram_interface.cc` line by line and document the actual limiter logic.