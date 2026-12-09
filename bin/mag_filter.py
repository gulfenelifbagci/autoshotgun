#!/usr/bin/env python3
"""MAG tiers from a CheckM2 quality report (MIMAG thresholds).

HQ : completeness >  hq_completeness and contamination <  hq_contamination
MQ : completeness >= mq_completeness and contamination <  mq_contamination
low: everything else (left out)

Writes HQ/<bin>.fa, MQ/<bin>.fa, mag_quality.tsv (one row per HQ/MQ MAG with all CheckM2
columns) and mags_per_sample_mqc.tsv (MultiQC custom content). Bin names are <sample>__<bin>.
"""
import argparse
import csv
import os
import shutil
from collections import defaultdict


def tier(comp, cont, a):
    if comp > a.hq_completeness and cont < a.hq_contamination:
        return "HQ"
    if comp >= a.mq_completeness and cont < a.mq_contamination:
        return "MQ"
    return "low"


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--report", required=True)
    p.add_argument("--bins", required=True)
    p.add_argument("--outdir", default=".")
    p.add_argument("--hq-completeness", type=float, default=90)
    p.add_argument("--hq-contamination", type=float, default=5)
    p.add_argument("--mq-completeness", type=float, default=50)
    p.add_argument("--mq-contamination", type=float, default=10)
    a = p.parse_args()

    rows = list(csv.DictReader(open(a.report), delimiter="\t"))
    for t in ("HQ", "MQ"):
        os.makedirs(os.path.join(a.outdir, t), exist_ok=True)

    extra = [c for c in (rows[0].keys() if rows else []) if c not in ("Name", "Completeness", "Contamination")]
    counts = defaultdict(lambda: {"HQ": 0, "MQ": 0, "low": 0})
    with open(os.path.join(a.outdir, "mag_quality.tsv"), "w") as out:
        out.write("\t".join(["MAG", "Sample", "Tier", "Completeness", "Contamination"] + extra) + "\n")
        for r in sorted(rows, key=lambda r: r["Name"]):
            name = r["Name"]
            sample = name.split("__")[0]
            comp, cont = float(r["Completeness"]), float(r["Contamination"])
            t = tier(comp, cont, a)
            counts[sample][t] += 1
            if t == "low":
                continue
            src = os.path.join(a.bins, name + ".fa")
            if not os.path.exists(src):
                raise SystemExit(f"Bin file not found for CheckM2 row {name}: {src}")
            shutil.copy(src, os.path.join(a.outdir, t, name + ".fa"))
            out.write("\t".join([name, sample, t, r["Completeness"], r["Contamination"]] + [r[c] for c in extra]) + "\n")

    with open(os.path.join(a.outdir, "mags_per_sample_mqc.tsv"), "w") as f:
        f.write("# id: 'mags_per_sample'\n# section_name: 'MAGs per sample (CheckM2, MIMAG tiers)'\n"
                f"# description: 'DAS Tool bins by quality. HQ: completeness > {a.hq_completeness:g} %, contamination < {a.hq_contamination:g} %; "
                f"MQ: completeness >= {a.mq_completeness:g} %, contamination < {a.mq_contamination:g} %. Low-quality bins are not used further.'\n"
                "# plot_type: 'bargraph'\n# pconfig:\n#     id: 'mags_per_sample_plot'\n#     title: 'MAGs per sample'\n#     ylab: 'Bins'\n")
        f.write("Sample\tHQ\tMQ\tlow\n")
        for s in sorted(counts):
            c = counts[s]
            f.write(f"{s}\t{c['HQ']}\t{c['MQ']}\t{c['low']}\n")

    tot = {t: sum(c[t] for c in counts.values()) for t in ("HQ", "MQ", "low")}
    print(f"Bins: {len(rows)}  HQ: {tot['HQ']}  MQ: {tot['MQ']}  low (left out): {tot['low']}")


if __name__ == "__main__":
    main()
