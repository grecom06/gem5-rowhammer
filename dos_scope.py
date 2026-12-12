#!/usr/bin/env python3
"""
dos_scope.py — A9: cross-tenant denial of service from shared-bucket scope.

Runs one aggressor + one co-tenant victim-reader at a fixed budget, under both
--rl-scope settings. Under 'requestor' the victim has its own bucket and stays
fast; under 'domain' the victim shares a bucket with the aggressor and gets
starved. We reported ~652 ns (requestor) vs ~77,939 ns (domain), ~120x. The
victim-reader is intentionally ON here -- this is a latency measurement, not a
flip run.

Run from the repo root with the section-3 runtime env (no venv):
    python3 dos_scope.py
    python3 dos_scope.py --budget 4500 --reps 5
"""

import argparse, csv, json, os, subprocess

TICKS_PER_NS = 1000.0


def gen_avg_latency_ns(data, prefix):
    gens = data.get("generator_stats")
    if not isinstance(gens, dict):
        return None
    vals = [float(s["avgReadLatency"]) / TICKS_PER_NS
            for n, s in gens.items()
            if n.startswith(prefix) and isinstance(s, dict)
            and s.get("avgReadLatency") is not None]
    return sum(vals) / len(vals) if vals else None


def scalar(data, key):
    out = []
    def walk(x):
        if isinstance(x, dict):
            for k, v in x.items():
                out.append(float(v)) if k == key and not isinstance(v, (dict, list)) else walk(v)
        elif isinstance(x, list):
            for v in x:
                walk(v)
    walk(data)
    return out[0] if out else 0.0


def parse_args():
    p = argparse.ArgumentParser(description="A9 cross-tenant DoS by scope")
    p.add_argument("--gem5", default="build/X86/gem5.opt")
    p.add_argument("--hammer", default="configs/dram/rowhammer/TrafficGen/hammer.py")
    p.add_argument("--device-map",
                   default="util/hammersim/row_experiment_vendor_b/dimm0.bank-4.json")
    p.add_argument("--outdir", default="m5out/dos")
    p.add_argument("--budget", type=int, default=4500)
    p.add_argument("--scopes", nargs="+", default=["requestor", "domain"])
    p.add_argument("--reps", type=int, default=3)
    p.add_argument("--victims", default="50")
    p.add_argument("--pattern", default="double")
    p.add_argument("--period-min", default="1000000")
    p.add_argument("--period-max", default="1300000")
    return p.parse_args()


def main():
    a = parse_args()
    os.makedirs(a.outdir, exist_ok=True)
    # --victim-reader ON: the co-tenant whose latency we measure.
    attack = ["--victims", a.victims, "--pattern", a.pattern,
              "--period-min", a.period_min, "--period-max", a.period_max,
              "--device-map", a.device_map, "--rl-budget", str(a.budget),
              "--victim-reader"]

    for scope in a.scopes:
        for r in range(1, a.reps + 1):
            out = os.path.join(a.outdir, f"{scope}-r{r}")
            cmd = [a.gem5, "-d", out, a.hammer] + attack + ["--rl-scope", scope]
            print(f">>> scope={scope} rep={r} -> {out}")
            with open(out + ".log", "w") as lf:
                rc = subprocess.call(cmd, stdout=lf, stderr=subprocess.STDOUT)
            if rc != 0:
                print(f"    run FAILED (rc={rc}); see {out}.log")

    def avg(vals):
        vals = [v for v in vals if v is not None]
        return sum(vals) / len(vals) if vals else float("nan")

    header = ["scope", "reps", "victimLat_ns", "aggrLat_ns", "rlDenials"]
    widths = [10, 6, 16, 16, 16]
    fmt = lambda cols: "".join(str(c).rjust(w) for c, w in zip(cols, widths))
    print("\n" + fmt(header))

    rows = []
    for scope in a.scopes:
        sums = []
        for r in range(1, a.reps + 1):
            sp = os.path.join(a.outdir, f"{scope}-r{r}", "summary.json")
            if os.path.exists(sp):
                with open(sp) as f:
                    sums.append(json.load(f))
        row = [scope, len(sums),
               f"{avg([gen_avg_latency_ns(s, 'victim') for s in sums]):.1f}",
               f"{avg([gen_avg_latency_ns(s, 'aggressor') for s in sums]):.1f}",
               f"{avg([scalar(s, 'rlDenials') for s in sums]):.1f}"]
        rows.append(row)
        print(fmt(row))

    with open(os.path.join(a.outdir, "results.csv"), "w", newline="") as f:
        w = csv.writer(f); w.writerow(header); w.writerows(rows)
    print(f"\nwrote {os.path.join(a.outdir, 'results.csv')}")


if __name__ == "__main__":
    main()