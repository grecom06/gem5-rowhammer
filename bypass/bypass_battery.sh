#!/bin/bash
# Memory Band-Aid bypass battery. Run from repo root.
# Each run: double-sided on victim 293 (aggressors 292/294, bank 4), corruption on.
# Hammer params chosen so a SINGLE requestor stays under budget but the attack
# can still cross threshold when the limiter is evaded.
set -u
G=./build/X86/gem5.opt
H=configs/dram/rowhammer/TrafficGen/hammer.py
COMMON="--corruption --period-min 600000 --period-max 800000 --rh-threshold 8000"
BUDGET=4500   # single-requestor budget < threshold(8000); 2 requestors = 9000 > 8000

run () { # name  extra-args...
  local name="$1"; shift
  timeout 400 $G -d m5out/bp-$name $H $COMMON "$@" 2>&1 | \
    grep -E "RowHammer stats" | sed "s/^/[$name] /"
}

echo "### 1. OFF baseline (no limiter)"
run off --victims 293

echo "### 2. ON, correctly targeted (budget $BUDGET < threshold, throttle matches 'aggressor')"
run on_correct --victims 293 --rl-budget $BUDGET --rl-throttle aggressor

echo "### 3. A1 name evasion (limiter ON but throttle targets 'cpu', misses aggressor gens)"
run a1_nameevade --victims 293 --rl-budget $BUDGET --rl-throttle cpu

echo "### 4. A2 multi-requestor, per-requestor scope (2 gens per aggressor row, each under budget)"
run a2_requestor --aggressors 292,292,294,294 --rl-budget $BUDGET --rl-scope requestor

echo "### 5. A2 closed by domain scope (shared bucket across requestors)"
run a2_domain --aggressors 292,292,294,294 --rl-budget $BUDGET --rl-scope domain

echo "### DONE. Pulling key stats from summary.json files:"
for d in off on_correct a1_nameevade a2_requestor a2_domain; do
  f=m5out/bp-$d/summary.json
  [ -f "$f" ] && python3 -I -c "
import json,sys
s=json.load(open('$f')).get('rowhammer_stats',{})
print(f'$d  flips={s.get(\"rowHammerTotalBitflips\",\"?\")}  maxActs={s.get(\"maxRowActsInWindow\",\"?\")}  denials={s.get(\"rlDenials\",\"?\")}  charged={s.get(\"rlChargedOps\",\"?\")}')"
done
