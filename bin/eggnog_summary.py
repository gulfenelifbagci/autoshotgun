#!/usr/bin/env python3
"""Per-MAG counts from an eggNOG-mapper annotation table.

Input:  eggnog-mapper .annotations file. Protein names are "<MAG>::<protein>", as written by EGGNOG_MAPPER.
Output: one row per MAG with how many of its proteins were annotated and how many distinct KEGG
        Orthology entries, KEGG pathways, KEGG modules, CAZy families and COG categories it carries.

The per-protein table keeps every detail; this is the summary that answers "what can this genome do".
"""
import csv
import sys
from collections import defaultdict

EMPTY = {"", "-", "NA"}


def split_field(value):
    """emapper separates multiple values with commas and marks a missing one with '-'."""
    if value is None or value.strip() in EMPTY:
        return []
    return [v.strip() for v in value.split(",") if v.strip() not in EMPTY]


def main(src, dst):
    counts = defaultdict(lambda: {"proteins": 0, "KO": set(), "path": set(),
                                  "mod": set(), "cazy": set(), "cog": set()})
    header = None
    with open(src, newline="") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line:
                continue
            if line.startswith("##"):          # emapper writes its command line in ## lines
                continue
            if line.startswith("#"):           # the single # line is the header
                if header is None:
                    header = line.lstrip("#").split("\t")
                continue
            if header is None:
                sys.exit(f"{src}: no header line found")
            row = dict(zip(header, line.split("\t")))
            query = row.get("query", "")
            mag = query.split("::")[0] if "::" in query else "unknown"
            c = counts[mag]
            c["proteins"] += 1
            c["KO"].update(split_field(row.get("KEGG_ko")))
            c["path"].update(p for p in split_field(row.get("KEGG_Pathway")) if p.startswith("ko"))
            c["mod"].update(split_field(row.get("KEGG_Module")))
            c["cazy"].update(split_field(row.get("CAZy")))
            cog = (row.get("COG_category") or "").strip()
            if cog not in EMPTY:
                c["cog"].update(ch for ch in cog if ch.isalpha())

    with open(dst, "w", newline="") as out:
        w = csv.writer(out, delimiter="\t", lineterminator="\n")
        w.writerow(["MAG", "proteins_annotated", "KO", "KEGG_pathways",
                    "KEGG_modules", "CAZy", "COG_categories"])
        for mag in sorted(counts):
            c = counts[mag]
            w.writerow([mag, c["proteins"], len(c["KO"]), len(c["path"]),
                        len(c["mod"]), len(c["cazy"]), len(c["cog"])])


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: eggnog_summary.py <annotations.tsv> <out.tsv>")
    main(sys.argv[1], sys.argv[2])
