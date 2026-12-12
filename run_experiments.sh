#!/usr/bin/env bash
# Memory Band-Aid experiment suite. Run from ~/EECS573/gem5-rowhammer.
# Usage: nohup ./run_experiments.sh > suite_run.log 2>&1 &
# Re-running skips any experiment that already has a summary.json.
set -u

GEM5=./build/X86/gem5.opt
HAM=configs/dram/rowhammer/TrafficGen/hammer.py
MAP=util/hammersim/row_experiment_vendor_b/dimm0.bank-4.json
TIMING="--period-min 1000000 --period-max 1300000"
BASE="--victims 50 --pattern double $TIMING --device-map $MAP"
OUT=m5out/suite
LOG=$OUT/commands.log
mkdir -p "$OUT"

# run NAME ARGS...  -> m5out/suite/NAME/summary.json
run() {
  name=$1; shift
  dir=$OUT/$name
  if [ -f "$dir/summary.json" ]; then echo "skip $name"; return; fi
  echo "[$name] $GEM5 -d $dir $HAM $*" >> "$LOG"
  echo "running $name"
  $GEM5 -d "$dir" $HAM "$@" > "$OUT/$name.log" 2>&1 || echo "[$name] FAILED, see $OUT/$name.log" | tee -a "$LOG"
}

# 0. Sanity: aggressor map
$GEM5 $HAM --victims 50 --print-map --device-map $MAP > "$OUT/print_map_victim50.txt" 2>&1

# 1. Baseline: MBA off vs on (3 reps each to see run-to-run variation)
for r in 1 2 3; do
  run "baseline_off_r$r" $BASE
  run "baseline_on20000_r$r" $BASE --rl-budget 20000
done

# 2. Budget sweep (single run each; sweep_budget.py already covers 5 reps of 4 budgets)
for b in 2000 5000 10000 20000 30000 40000 45000 50000 53000; do
  run "budget_$b" $BASE --rl-budget $b
done

# 3. Attack patterns, off vs on
for p in single half-double many-sided; do
  run "pattern_${p}_off" --victims 50 --pattern $p $TIMING --device-map $MAP
  run "pattern_${p}_on20000" --victims 50 --pattern $p $TIMING --device-map $MAP --rl-budget 20000
done

# 4. Attack intensity (slow / fast), off vs on
run "timing_slow_off" --victims 50 --pattern double --period-min 2000000 --period-max 2600000 --device-map $MAP
run "timing_slow_on20000" --victims 50 --pattern double --period-min 2000000 --period-max 2600000 --device-map $MAP --rl-budget 20000
run "timing_fast_off" --victims 50 --pattern double --period-min 500000 --period-max 650000 --device-map $MAP
run "timing_fast_on20000" --victims 50 --pattern double --period-min 500000 --period-max 650000 --device-map $MAP --rl-budget 20000

# 5. Multiple victims (check aggressor mapping in print_map_multi.txt; may fail if row 200 is not in the map)
$GEM5 $HAM --victims 50,200 --print-map --device-map $MAP > "$OUT/print_map_multi.txt" 2>&1
run "multi_off" --victims 50,200 --pattern double $TIMING --device-map $MAP
run "multi_on20000" --victims 50,200 --pattern double $TIMING --device-map $MAP --rl-budget 20000

# 6. Configuration bypass tests (from the paper)
# window in ticks (assumed 1 tick = 1 ps; default 64 ms = 64000000000). Confirm with --help.
run "window_64ms" $BASE --rl-budget 20000 --rl-window 64ms
run "window_8ms"  $BASE --rl-budget 20000 --rl-window 8ms
run "window_1ms"  $BASE --rl-budget 20000 --rl-window 1ms
run "scope_requestor" $BASE --rl-budget 20000 --rl-scope requestor
run "scope_domain"    $BASE --rl-budget 20000 --rl-scope domain
run "count_acts"      $BASE --rl-budget 20000 --rl-count acts
run "count_accesses"  $BASE --rl-budget 20000 --rl-count accesses
run "mode_per_bank"   $BASE --rl-budget 20000 --rl-mode per_bank
run "mode_global"     $BASE --rl-budget 20000 --rl-mode global

# 7. Falling threshold: fixed budget 6000, vary flip threshold (A4)
for t in 3000 5000 7000 9000 12000; do
  run "threshold_${t}_budget6000" $BASE --rl-budget 6000 --rh-threshold $t
done

# 8. Victim latency (needs --victim-reader; kept separate from bitflip runs)
run "latency_off"            $BASE --victim-reader
run "latency_on_requestor"   $BASE --victim-reader --rl-budget 20000 --rl-scope requestor
run "latency_on_domain"      $BASE --victim-reader --rl-budget 20000 --rl-scope domain

# 9. Collect results into one CSV
python3 - <<'PY'
import json, glob, os, csv
KEYS = ["rowHammerTotalBitflips","rowHammerSingleSidedBitflips","rowHammerDoubleSidedBitflips",
        "rowHammerHalfDoubleBitflips","maxRowActsInWindow","rlDenials","rlChargedOps","rlWakeups"]
def flat(d, out):
    if isinstance(d, dict):
        for k, v in d.items():
            if isinstance(v, (dict, list)): flat(v, out)
            else: out.setdefault(k, v)
    elif isinstance(d, list):
        for v in d: flat(v, out)
    return out
rows = []
for f in sorted(glob.glob("m5out/suite/*/summary.json")):
    name = f.split("/")[-2]
    try: d = flat(json.load(open(f)), {})
    except Exception as e: d = {}
    row = {"experiment": name}
    for k in KEYS: row[k] = d.get(k, "")
    for k in d:
        if "lat" in k.lower() and k not in row: row[k] = d[k]
    rows.append(row)
cols = sorted({k for r in rows for k in r}, key=lambda c: (c != "experiment", c not in KEYS, c))
with open("m5out/suite/results.csv", "w", newline="") as fh:
    w = csv.DictWriter(fh, fieldnames=cols); w.writeheader(); w.writerows(rows)
print("wrote m5out/suite/results.csv with", len(rows), "experiments")
PY

# 10. Copy small result files into TEST_CASES/suite for committing (no big gem5 output)
mkdir -p TEST_CASES/suite
for d in "$OUT"/*/; do
  n=$(basename "$d")
  [ -f "$d/summary.json" ] && mkdir -p "TEST_CASES/suite/$n" && cp "$d/summary.json" "TEST_CASES/suite/$n/"
done
cp "$OUT/results.csv" "$OUT/commands.log" "$OUT"/print_map_*.txt TEST_CASES/suite/ 2>/dev/null
echo "done. See TEST_CASES/suite/ and TEST_CASES/suite/results.csv"