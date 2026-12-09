#!/usr/bin/env python3
"""Builds tests/data: a small, real-genome mock community for -profile test (run once; the result is committed).

Community: three small bacterial genomes (complete NCBI RefSeq sequences) at different abundances in three
samples, so the binners have a coverage signal to separate them; plus reads from a "host" (human mitochondrial
genome) that host removal must take out. Reads are simulated here (paired 2 x 150 bp, insert 350 +/- 30 bp,
0.5 % substitution errors), so the data set needs no tool to build and is identical on every run (seed 42).

    python3 tests/make_test_data.py            # downloads 4 sequences from NCBI (~2.5 MB), writes tests/data/
"""
import gzip
import os
import random
import sys
import urllib.request

OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "data")
EFETCH = "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=nuccore&rettype=fasta&retmode=text&id="

GENOMES = {   # accession: short name. Small genomes, far apart (no two in one species), complete sequences.
    "NC_000908.2": "Mycoplasmoides_genitalium_G37",
    "NC_002528.1": "Buchnera_aphidicola_APS",
    "NC_002162.1": "Ureaplasma_parvum_serovar3",
}
HOST = ("NC_012920.1", "Homo_sapiens_chrM")

# mean fold coverage of each genome per sample: different profiles across samples = coverage signal for binning
COVERAGE = {
    "T1": {"NC_000908.2": 20, "NC_002528.1": 6, "NC_002162.1": 12},
    "T2": {"NC_000908.2": 8, "NC_002528.1": 18, "NC_002162.1": 6},
    "T3": {"NC_000908.2": 12, "NC_002528.1": 10, "NC_002162.1": 20},
}
HOST_FRACTION = 0.05   # share of read pairs from the host
READ_LEN, INSERT, INSERT_SD, ERROR = 150, 350, 30, 0.005
COMP = str.maketrans("ACGTN", "TGCAN")


def fetch(acc):
    with urllib.request.urlopen(EFETCH + acc, timeout=120) as r:
        lines = r.read().decode().splitlines()
    if not lines or not lines[0].startswith(">"):
        sys.exit(f"Download of {acc} failed")
    return "".join(l.strip().upper() for l in lines[1:])


def mutate(seq, rnd):
    s = list(seq)
    for i in range(len(s)):
        if rnd.random() < ERROR:
            s[i] = rnd.choice([b for b in "ACGT" if b != s[i]])
    return "".join(s)


def pairs(seq, n, rnd, tag):
    for k in range(n):
        ins = max(READ_LEN, int(rnd.gauss(INSERT, INSERT_SD)))
        start = rnd.randrange(0, len(seq) - ins)
        frag = seq[start:start + ins]
        if rnd.random() < 0.5:
            frag = frag.translate(COMP)[::-1]
        r1 = mutate(frag[:READ_LEN], rnd)
        r2 = mutate(frag[-READ_LEN:].translate(COMP)[::-1], rnd)
        yield f"{tag}_{k}", r1, r2


def main():
    os.makedirs(OUT, exist_ok=True)
    rnd = random.Random(42)
    seqs = {acc: fetch(acc) for acc in list(GENOMES) + [HOST[0]]}
    for acc, s in seqs.items():
        print(f"{acc}  {len(s):>9,} bp  {GENOMES.get(acc, HOST[1])}")

    with gzip.GzipFile(os.path.join(OUT, "host.fa.gz"), "wb", mtime=0) as f:
        f.write(f">{HOST[0]} {HOST[1]}\n{seqs[HOST[0]]}\n".encode())

    q = "I" * READ_LEN
    sheet = ["sample,run,fastq_1,fastq_2"]
    for sample, cov in COVERAGE.items():
        reads = []
        for acc, c in cov.items():
            n = int(c * len(seqs[acc]) / (2 * READ_LEN))
            reads += list(pairs(seqs[acc], n, rnd, acc.split(".")[0]))
        n_host = int(len(reads) * HOST_FRACTION / (1 - HOST_FRACTION))
        reads += list(pairs(seqs[HOST[0]], n_host, rnd, "host"))
        rnd.shuffle(reads)
        # sample T1 is split into two runs, so the run-joining step is tested too
        runs = [("run1", reads[: len(reads) // 2]), ("run2", reads[len(reads) // 2:])] if sample == "T1" else [("run1", reads)]
        for run, rr in runs:
            names = []
            for mate in (1, 2):
                fn = f"{sample}_{run}_R{mate}.fastq.gz"
                with gzip.GzipFile(os.path.join(OUT, fn), "wb", mtime=0) as f:
                    for name, r1, r2 in rr:
                        f.write(f"@{name}/{mate}\n{r1 if mate == 1 else r2}\n+\n{q}\n".encode())
                names.append(fn)
            sheet.append(f"{sample},{run},{names[0]},{names[1]}")
        print(f"{sample}: {len(reads):,} read pairs ({n_host:,} host)")

    with open(os.path.join(OUT, "samplesheet.csv"), "w") as f:
        f.write("\n".join(sheet) + "\n")
    with open(os.path.join(OUT, "README.md"), "w") as f:
        f.write("# Test data\n\nMade by `tests/make_test_data.py` (seed 42): simulated 2 x 150 bp reads from\n\n" +
                "".join(f"- {a} {n}\n" for a, n in GENOMES.items()) +
                f"- host: {HOST[0]} {HOST[1]} ({HOST_FRACTION:.0%} of pairs)\n\nCoverage per sample:\n\n" +
                "| sample | " + " | ".join(GENOMES.values()) + " |\n|---|" + "---|" * len(GENOMES) + "\n" +
                "".join(f"| {s} | " + " | ".join(f"{c[a]}x" for a in GENOMES) + " |\n" for s, c in COVERAGE.items()) +
                "\nSample T1 is split into two runs (run1, run2) to test joining.\n")


if __name__ == "__main__":
    main()
