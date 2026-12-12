#!/usr/bin/env python3
"""
sweep_threshold.py — A4: fixed-budget limiter vs a falling flip threshold.

Holds the rate-limiter budget fixed and sweeps --rh-threshold downward, the
way future DRAM gets more vulnerable while a deployed budget stays put. Shows
the crossover: 0 flips while the threshold sits above the budget, then flips
once it drops below (budget 6000 -> 0 flips at thr>=6000, ~87-99 at thr<6000,
maxRowActsInWindow pinned ~bud-1). Limiter is ON the whole time; no
--victim-reader (this is a flip run).

Run from the repo root with the section-3 runtime env (no venv):
    python3 sweep_threshold.py
    python3 sweep_threshold.py --budget 6000 --thresholds 8000 6000 4000 --reps 5
"""

import argparse, csv, json, os, subprocess

SCALARS = ["rowHammerTotalBitflips", "maxRowActsInWindow", "rlDenials"]


def flatten(data):
    flat = {}
    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                walk(v) if isinstance(v, (dict, list)) else flat.__setitem__(k, v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(data)
    return flat


def parse_args():
    p = argparse.ArgumentParser(description="A4 fixed-budget threshold sweep")
    p.add_argument("--gem5", default="build/X86/gem5.opt")
    p.add_argument("--hammer", default="configs/dram/rowhammer/TrafficGen/hammer.py")
    p.add_argument("--device-map",
                   default="util/hammersim/row_experiment_vendor_b/dimm0.bank-4.json")
    p.add_argument("--outdir", default="m5out/thr")
    p.add_argument("--budget", type=int, default=6000)
    p.add_argument("--thresholds", nargs="+", type=int,
                   default=[8000, 7000, 6000, 5000, 4000, 3000, 2000])
    p.add_argument("--reps", type=int, default=3)
    p.add_argument("--victims", default="50")
    p.add_argument("--pattern", default="double")
    p.add_argument("--period-min", default="1000000")
    p.add_argument("--period-max", default="1300000")
    return p.parse_args()


def main():
    a = parse_args()
    os.makedirs(a.outdir, exist_ok=True)
    attack = ["--victims", a.victims, "--pattern", a.pattern,
              "--period-min", a.period_min, "--period-max", a.period_max,
              "--device-map", a.device_map, "--rl-budget", str(a.budget)]

    for thr in a.thresholds:
        for r in range(1, a.reps + 1):
            out = os.path.join(a.outdir, f"thr{thr}-r{r}")
            cmd = [a.gem5, "-d", out, a.hammer] + attack + ["--rh-threshold", str(thr)]
            print(f">>> budget={a.budget} threshold={thr} rep={r} -> {out}")
            with open(out + ".log", "w") as lf:
                rc = subprocess.call(cmd, stdout=lf, stderr=subprocess.STDOUT)
            if rc != 0:
                print(f"    run FAILED (rc={rc}); see {out}.log")

    def avg(vals):
        vals = [v for v in vals if v is not None]
        return sum(vals) / len(vals) if vals else float("nan")

    header = ["threshold", "reps"] + SCALARS
    widths = [10, 6] + [max(14, len(h)) for h in header[2:]]
    fmt = lambda cols: "".join(str(c).rjust(w) for c, w in zip(cols, widths))
    print(f"\n(budget fixed at {a.budget})\n" + fmt(header))

    rows = []
    for thr in a.thresholds:
        flats = []
        for r in range(1, a.reps + 1):
            sp = os.path.join(a.outdir, f"thr{thr}-r{r}", "summary.json")
            if os.path.exists(sp):
                with open(sp) as f:
                    flats.append(flatten(json.load(f)))
        row = [thr, len(flats)]
        for s in SCALARS:
            row.append(f"{avg([float(f.get(s, 0)) for f in flats]):.1f}")
        rows.append(row)
        print(fmt(row))

    with open(os.path.join(a.outdir, "results.csv"), "w", newline="") as f:
        w = csv.writer(f); w.writerow(header); w.writerows(rows)
    print(f"\nwrote {os.path.join(a.outdir, 'results.csv')}")


if __name__ == "__main__":
    main()