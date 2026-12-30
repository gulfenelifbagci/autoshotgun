#!/usr/bin/env python3
"""Final tables of autoshotgun. Every input is optional: a table is written only when its inputs exist.

Inputs (all in one folder, recognised by name):
  *_reads.tsv, *_host_removal.tsv, *_contig_filter.tsv, *_dastool_summary.tsv   per-sample statistics
  mag_quality.tsv                         CheckM2 + tier (MAG_FILTER)
  *.fa                                    HQ/MQ MAG sequences (which contig is in which MAG)
  gtdbtk.*.summary.tsv                    GTDB-Tk taxonomy
  Cdb.csv, Wdb.csv                        dRep species clusters and representatives
  *_coverm.tsv                            CoverM per sample
  *.amrfinder.tsv                         AMRFinderPlus per MAG
  *_card.tsv, aro_index.tsv               DIAMOND hits vs CARD per sample, CARD annotation
  *_plasmid_summary.tsv, *_virus_summary.tsv   geNomad per sample
  dbcan_overview.tsv                      dbCAN
  sample_metadata.tsv                     extra samplesheet columns (group, sex, ...): added after Sample in every table

Outputs:
  sample_summary.tsv        reads, host %, contigs, bins and MAGs per sample
  mag_catalog.tsv           one row per MAG: quality, taxonomy, species cluster, AMR, mobile elements, CAZymes
  species_clusters.tsv      one row per species cluster (dRep)
  species_abundance.tsv     relative abundance (%) of each species representative per sample (CoverM)
  amr_mag_hits.tsv          all AMRFinderPlus hits with sample, tier and species
  card_hits.tsv             contig-level ARG hits with CARD annotation, location (in_MAG / unbinned / short_contig),
                            MAG, species and geNomad plasmid/virus call of the contig
  cazymes_per_mag.tsv       CAZyme classes per MAG (dbCAN, >= 2 of 3 methods agree)
  *_mqc.tsv                 the same, shortened, for MultiQC
"""
import argparse
import csv
import glob
import os
import re
from collections import Counter, defaultdict

CAZY = ["GH", "GT", "PL", "CE", "AA", "CBM"]


def tsv(path, delimiter="\t"):
    with open(path, newline="") as f:
        return list(csv.DictReader((l for l in f if not l.startswith("#")), delimiter=delimiter))


def files(d, pattern):
    return sorted(glob.glob(os.path.join(d, pattern)))


def sample_of(path, suffix):
    return os.path.basename(path)[: -len(suffix)]


META_COLS, META = [], {}   # extra samplesheet columns and their values per sample (sample_metadata.tsv)


def with_metadata(header, rows):
    """Insert the samplesheet metadata columns right after the Sample column (tables without one: unchanged)."""
    if not META_COLS or "Sample" not in header:
        return header, rows
    i = header.index("Sample") + 1
    return (header[:i] + META_COLS + header[i:],
            [list(r[:i]) + [META.get(r[i - 1], {}).get(c, "NA") for c in META_COLS] + list(r[i:]) for r in rows])


def write(path, header, rows):
    header, rows = with_metadata(header, rows)
    with open(path, "w") as f:
        f.write("\t".join(header) + "\n")
        for r in rows:
            f.write("\t".join("" if v is None else str(v) for v in r) + "\n")


def pick(row, *names, default=""):
    for n in names:
        if n in row and row[n] not in (None, ""):
            return row[n]
    return default


def contig_of_protein(p):
    return re.sub(r"_\d+$", "", p)


def contig_length(c):
    m = re.search(r"length_(\d+)", c)
    return int(m.group(1)) if m else None


def mqc_header(id_, name, desc, plot="table"):
    return f"# id: '{id_}'\n# section_name: '{name}'\n# description: '{desc}'\n# plot_type: '{plot}'\n"


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--inputs", required=True)
    p.add_argument("--outdir", default=".")
    p.add_argument("--min-contig-len", type=int, default=2000)
    p.add_argument("--whole-gene", type=float, default=80)
    a = p.parse_args()
    d, o = a.inputs, a.outdir
    out = lambda name: os.path.join(o, name)

    md = os.path.join(d, "sample_metadata.tsv")
    if os.path.exists(md):
        with open(md, newline="") as f:
            r = csv.reader(f, delimiter="\t")
            META_COLS.extend(next(r)[1:])
            for row in r:
                if row:
                    META[row[0]] = dict(zip(META_COLS, row[1:]))
        print(f"sample_metadata.tsv: {len(META)} samples, columns {', '.join(META_COLS)}")

    # ---------------------------------------------------------------- MAGs
    quality = {}
    if os.path.exists(os.path.join(d, "mag_quality.tsv")):
        quality = {r["MAG"]: r for r in tsv(os.path.join(d, "mag_quality.tsv"))}

    contig2mag = {}   # (sample, contig) -> MAG
    for f in files(d, "*.fa"):
        mag = os.path.basename(f)[:-3]
        if mag not in quality:
            continue
        sample = mag.split("__")[0]
        for line in open(f):
            if line.startswith(">"):
                contig2mag[(sample, line[1:].split()[0])] = mag

    tax = {}
    for f in files(d, "gtdbtk.*.summary.tsv"):
        for r in tsv(f):
            ranks = dict(x.split("__", 1) for x in r["classification"].split(";") if "__" in x)
            tax[r["user_genome"]] = {
                "Domain": ranks.get("d", ""), "Phylum": ranks.get("p", ""), "Class": ranks.get("c", ""),
                "Order": ranks.get("o", ""), "Family": ranks.get("f", ""), "Genus": ranks.get("g", ""),
                "Species": ranks.get("s", ""), "Closest_ANI": pick(r, "closest_genome_ani", default="NA"),
                "GTDB_classification": r["classification"]}

    def species(m):
        t = tax.get(m)
        if not t:
            return "NA"
        return t["Species"] or (f"{t['Genus']} sp. (no GTDB species)" if t["Genus"] else "unclassified")

    cluster, rep_of_cluster = {}, {}
    if os.path.exists(os.path.join(d, "Cdb.csv")):
        cluster = {r["genome"][:-3]: r["secondary_cluster"] for r in tsv(os.path.join(d, "Cdb.csv"), ",")}
        rep_of_cluster = {r["cluster"]: r["genome"][:-3] for r in tsv(os.path.join(d, "Wdb.csv"), ",")}

    amr_hits = []
    for f in files(d, "*.amrfinder.tsv"):
        mag = os.path.basename(f)[: -len(".amrfinder.tsv")]
        for r in tsv(f):
            amr_hits.append((mag, r))

    plasmid, virus = set(), set()   # (sample, contig)
    # geNomad ran only if its tables exist (no database = step skipped): then the columns say NA, not 0
    has_genomad = bool(files(d, "*_plasmid_summary.tsv") or files(d, "*_virus_summary.tsv"))
    for f in files(d, "*_plasmid_summary.tsv"):
        s = sample_of(f, "_plasmid_summary.tsv")
        plasmid.update((s, r["seq_name"].split("|")[0]) for r in tsv(f))
    for f in files(d, "*_virus_summary.tsv"):
        s = sample_of(f, "_virus_summary.tsv")
        virus.update((s, r["seq_name"].split("|")[0]) for r in tsv(f))

    cazy = defaultdict(Counter)
    has_dbcan = os.path.exists(os.path.join(d, "dbcan_overview.tsv"))
    if has_dbcan:
        for r in tsv(os.path.join(d, "dbcan_overview.tsv")):
            n_tools = pick(r, "#ofTools", "#of Tools", default="0")
            if not n_tools.isdigit() or int(n_tools) < 2:
                continue
            mag = pick(r, "Gene ID", "Gene_ID").split("::")[0]
            fams = re.findall(r"\b(GH|GT|PL|CE|AA|CBM)\d+", pick(r, "Recommend Results", "dbCAN_hmm"))
            for c in set(fams):
                cazy[mag][c] += 1
            cazy[mag]["total"] += 1

    if quality:
        amr_per_mag = defaultdict(lambda: {"AMR": [], "classes": [], "STRESS": 0, "VIRULENCE": 0})
        for mag, r in amr_hits:
            t = pick(r, "Type", "Element type")
            if t == "AMR":
                amr_per_mag[mag]["AMR"].append(pick(r, "Element symbol", "Gene symbol"))
                c = pick(r, "Class")
                if c and c not in amr_per_mag[mag]["classes"]:
                    amr_per_mag[mag]["classes"].append(c)
            elif t in ("STRESS", "VIRULENCE"):
                amr_per_mag[mag][t] += 1
        mge = defaultdict(lambda: [0, 0])
        for (s, c), m in contig2mag.items():
            if (s, c) in plasmid:
                mge[m][0] += 1
            if (s, c) in virus:
                mge[m][1] += 1

        header = ["MAG", "Sample", "Tier", "Completeness", "Contamination", "Genome_Size", "Contig_N50", "GC_Content",
                  "Total_Contigs", "Phylum", "Class", "Order", "Family", "Genus", "Species", "Novel_species",
                  "Closest_ANI", "Species_cluster", "Cluster_representative", "n_AMR", "AMR_genes", "AMR_classes",
                  "n_STRESS", "n_VIRULENCE", "Plasmid_contigs", "Viral_contigs"]
        if has_dbcan:
            header += ["CAZymes"] + CAZY
        rows = []
        for m, q in sorted(quality.items(), key=lambda x: (x[1]["Sample"], x[1]["Tier"], x[0])):
            t = tax.get(m, {})
            c = cluster.get(m, "")
            am = amr_per_mag[m]
            row = [m, q["Sample"], q["Tier"], q["Completeness"], q["Contamination"], q.get("Genome_Size", ""),
                   q.get("Contig_N50", ""), q.get("GC_Content", ""), q.get("Total_Contigs", ""),
                   t.get("Phylum", "NA"), t.get("Class", "NA"), t.get("Order", "NA"), t.get("Family", "NA"),
                   t.get("Genus", "NA"), species(m), ("yes" if t and not t["Species"] else ("no" if t else "NA")),
                   t.get("Closest_ANI", "NA"), c or "NA", ("yes" if c and rep_of_cluster.get(c) == m else ("no" if c else "NA")),
                   len(am["AMR"]), ",".join(sorted(am["AMR"])) or "-", ",".join(am["classes"]) or "-",
                   am["STRESS"], am["VIRULENCE"], *(mge[m] if has_genomad else ["NA", "NA"])]
            if has_dbcan:
                row += [cazy[m]["total"]] + [cazy[m][x] for x in CAZY]
            rows.append(row)
        write(out("mag_catalog.tsv"), header, rows)
        print(f"mag_catalog.tsv: {len(rows)} MAGs")

    if cluster:
        members = defaultdict(list)
        for g, c in cluster.items():
            members[c].append(g)
        rows = []
        for c, ms in members.items():
            names = sorted({species(m) for m in ms})
            rep = rep_of_cluster.get(c, "NA")
            rows.append([c, rep, len(ms), len({m.split("__")[0] for m in ms}), species(rep),
                         "yes" if len(names) == 1 else "NO: " + " | ".join(names), ",".join(sorted(ms))])
        rows.sort(key=lambda r: (-r[3], -r[2], r[4]))
        write(out("species_clusters.tsv"),
              ["Cluster", "Representative", "N_MAGs", "N_samples", "GTDB_species", "Same_GTDB_species", "Members"], rows)
        print(f"species_clusters.tsv: {len(quality) or len(cluster)} MAGs -> {len(rows)} species clusters")

    # ---------------------------------------------------------------- abundance (CoverM)
    cov = {}
    for f in files(d, "*_coverm.tsv"):
        s = sample_of(f, "_coverm.tsv")
        for r in tsv(f):
            col = next((k for k in r if "Relative Abundance" in k), None)
            if col:
                cov.setdefault(r["Genome"], {})[s] = r[col]
    if cov:
        samples = sorted({s for v in cov.values() for s in v})
        genomes = sorted(g for g in cov if g != "unmapped") + (["unmapped"] if "unmapped" in cov else [])
        write(out("species_abundance.tsv"), ["Representative", "GTDB_species"] + samples,
              [[g, species(g) if g != "unmapped" else "reads in no representative"] + [cov[g].get(s, "0") for s in samples]
               for g in genomes])

    # ---------------------------------------------------------------- AMR in MAGs
    if amr_hits:
        cols = ["Element symbol", "Element name", "Type", "Subtype", "Class", "Subclass", "Method",
                "% Identity to reference", "% Coverage of reference", "Contig id"]
        rows = [[m.split("__")[0], m, quality.get(m, {}).get("Tier", "NA"), species(m)] +
                [pick(r, c, c.replace("Element", "Gene").replace("reference", "reference sequence")) for c in cols]
                for m, r in amr_hits]
        write(out("amr_mag_hits.tsv"), ["Sample", "MAG", "Tier", "GTDB_species", "Gene", "Gene_name", "Type", "Subtype",
                                       "Class", "Subclass", "Method", "Identity", "Coverage", "Contig"], rows)

    # ---------------------------------------------------------------- contig-level ARGs (CARD)
    card_files = files(d, "*_card.tsv")
    if card_files and os.path.exists(os.path.join(d, "aro_index.tsv")):
        aro = {r["ARO Accession"]: r for r in tsv(os.path.join(d, "aro_index.tsv"))}
        rows, loc_count = [], defaultdict(Counter)
        for f in card_files:
            s = sample_of(f, "_card.tsv")
            for line in open(f):
                # qlen and bits are in the published DIAMOND output for the user; the summary does not use them
                q, hit, ident, alen, _qlen, slen, ev, _bits = line.rstrip("\n").split("\t")
                parts = hit.split("|")
                acc = next((x for x in parts if x.startswith("ARO:")), "")
                gene = parts[-1]
                info = aro.get(acc, {})
                contig = contig_of_protein(q)
                length = contig_length(contig)
                mag = contig2mag.get((s, contig))
                if mag:
                    loc = "in_MAG"
                elif length is not None and length >= a.min_contig_len:
                    loc = "unbinned"
                else:
                    loc = "short_contig"
                covpct = 100 * float(alen) / float(slen) if float(slen) > 0 else 0
                mobile = ("plasmid" if (s, contig) in plasmid else ("virus" if (s, contig) in virus else "-")) if has_genomad else "NA"
                whole = covpct >= a.whole_gene
                loc_count[s][loc] += 1
                if whole:
                    loc_count[s]["whole_genes"] += 1
                rows.append([s, q, contig, length if length is not None else "NA", gene, acc, ident, f"{covpct:.1f}",
                             "yes" if whole else "no", ev, info.get("AMR Gene Family", ""), info.get("Drug Class", ""),
                             info.get("Resistance Mechanism", ""), loc, mag or "-",
                             quality.get(mag, {}).get("Tier", "-") if mag else "-", species(mag) if mag else "-", mobile])
        write(out("card_hits.tsv"), ["Sample", "Protein", "Contig", "Contig_length", "Gene", "ARO", "Identity",
                                     "CARD_coverage", "Whole_gene", "Evalue", "Gene_family", "Drug_class", "Mechanism",
                                     "Location", "MAG", "MAG_tier", "MAG_species", "Mobile_element"], rows)
        with open(out("card_location_mqc.tsv"), "w") as f:
            f.write(mqc_header("card_location", "Contig-level ARGs: where the genes are",
                               f"CARD hits per sample (identity >= 70 %). in_MAG: contig is part of an HQ/MQ MAG; "
                               f"unbinned: contig >= {a.min_contig_len} bp but in no MAG; short_contig: too short to be binned. "
                               f"Whole genes: >= {a.whole_gene:g} % of the CARD protein covered.", "bargraph"))
            f.write("Sample\tin_MAG\tunbinned\tshort_contig\n")
            for s in sorted(loc_count):
                c = loc_count[s]
                f.write(f"{s}\t{c['in_MAG']}\t{c['unbinned']}\t{c['short_contig']}\n")
        print(f"card_hits.tsv: {len(rows)} hits")

    if has_dbcan and quality:
        write(out("cazymes_per_mag.tsv"), ["MAG", "Sample", "Total"] + CAZY,
              [[m, m.split("__")[0], cazy[m]["total"]] + [cazy[m][x] for x in CAZY] for m in sorted(quality)])

    # ---------------------------------------------------------------- per-sample summary
    per = defaultdict(dict)
    for f in files(d, "*_reads.tsv"):
        for r in tsv(f):
            per[r["sample"]].update({"Runs": r["runs"], "Read_pairs": r["read_pairs"]})
    for f in files(d, "*_host_removal.tsv"):
        for r in tsv(f):
            per[r["sample"]].update({"Pairs_after_trimming": r["pairs_in"], "Pairs_clean": r["pairs_kept"], "Host_pct": r["pct_host"]})
            # PhiX and host come out of the same mapping pass but are counted apart (modules/local/host_removal.nf)
            if r.get("phix_reads") is not None:
                per[r["sample"]]["PhiX_reads"] = r["phix_reads"]
            if r.get("host_reads") is not None:
                per[r["sample"]]["Host_reads"] = r["host_reads"]
    for f in files(d, "*_contig_filter.tsv"):
        for r in tsv(f):
            vals = list(r.values())
            per[r["sample"]].update({"Contigs": vals[1], f"Contigs_ge_{a.min_contig_len}": vals[2]})
    for f in files(d, "*_dastool_summary.tsv"):
        s = sample_of(f, "_dastool_summary.tsv")
        per[s]["DAS_Tool_bins"] = len(tsv(f))
    for q in quality.values():
        per[q["Sample"]][q["Tier"] + "_MAGs"] = per[q["Sample"]].get(q["Tier"] + "_MAGs", 0) + 1
    if per:
        cols = ["Runs", "Read_pairs", "Pairs_after_trimming", "Pairs_clean", "Host_pct",
                "Host_reads", "PhiX_reads", "Contigs",
                f"Contigs_ge_{a.min_contig_len}", "DAS_Tool_bins", "HQ_MAGs", "MQ_MAGs"]
        cols = [c for c in cols if any(c in v for v in per.values())]
        rows = [[s] + [per[s].get(c, 0 if c.endswith("MAGs") else "NA") for c in cols] for s in sorted(per)]
        write(out("sample_summary.tsv"), ["Sample"] + cols, rows)
        header, rows = with_metadata(["Sample"] + cols, rows)
        with open(out("sample_summary_mqc.tsv"), "w") as f:
            f.write(mqc_header("sample_summary", "Per-sample summary",
                               "Read pairs after joining runs, after trimming and after host removal; contigs; DAS Tool bins; MAGs."
                               + (" Samplesheet columns: " + ", ".join(META_COLS) + "." if META_COLS else "")))
            f.write("\t".join(header) + "\n")
            for r in rows:
                f.write("\t".join(map(str, r)) + "\n")


if __name__ == "__main__":
    main()
