# Memory Band-Aid bypass experiments

Red-teaming the Memory Band-Aid rate limiter (the `rl_*` params added on the
`mem_band_aid` branch, merged into this branch). The limiter is a token bucket
keyed by `[requestor | rank | bank]`: capacity `rl_burst`, refill
`(rl_budget - rl_burst) / rl_window` tokens/tick, and in `acts` mode a
row-buffer hit is free.

All runs: double-sided, bank 4, device map `prob-005.json`, `--corruption`,
`--period-min 600000 --period-max 800000`, `--rh-threshold 8000`,
DDR4_2400_8x8, budget 4500. Flip counts vary by seed; repeat 3+ times and
report the spread.

## Findings

| Attack | Config | Flips (limiter ON) | Why |
|---|---|---|---|
| (control) correct config | single requestor, scope=requestor, window=64ms | 0 | limiter holds against the textbook attack |
| A1 name evasion | `--rl-throttle cpu` (misses the aggressor gens) | 99 | a requestor not in the throttle set is never charged |
| A2 multi-requestor | `--aggressors 292,292,294,294`, scope=requestor | 72 | each requestor has its own bucket, so one row absorbs ~2x budget (maxActs 8998 > 8000) |
| A2 fix | same, `--rl-scope domain` | 0 | shared bucket closes it, but throttles the whole domain |
| A6 window < tREFW | `--rl-window 8ms` | 99 | budget is per-window; over 64ms tREFW ~8x budget gets through. `maxRowActsInWindow` masks it. aggrLat only ~361 ns |

See `trial_log.csv` for the exact per-run numbers and `attack_ideas_additions.csv`
for the full idea list (including A5 RowPress, untested, which targets the free
row-hit rule rather than a misconfig).

## Reproduce

Build `build/X86/gem5.opt` from this branch, then from the repo root:

```bash
bash bypass/bypass_battery.sh
```

Each run writes `m5out/bp-<name>/summary.json` with the command and every
`rowHammer*` / `rl*` stat.
