# Troubleshooting

Problems met on real data, with what to check and what to do. TRUBA-specific problems (lock errors, dropped SSH, queue limits) are in [truba.md](truba.md#3-when-something-goes-wrong).

- [First steps for any failed run](#first-steps-for-any-failed-run)
- [Input](#input)
- [Few or no MAGs](#few-or-no-mags)
- [Memory and time](#memory-and-time)
- [Databases](#databases)
- [Steps that report zero instead of failing](#steps-that-report-zero-instead-of-failing)

## First steps for any failed run

1. **Read the error block** Nextflow prints at the end: it names the failed step, its exit status and its work folder.
2. **Look in the work folder:** `.command.err` has the tool's own error, `.command.sh` the exact command, `.command.log` the cluster job log.
3. **Fix the cause, then run the same command again with `-resume`.** Finished steps are reused; only the rest runs.
4. **Exit status 137 or 140** means the step ran out of memory or time. Every step is retried once with twice the memory and time; a second failure stops the run (see [Memory and time](#memory-and-time)).

## Input

### A sample fails early, or `FASTQC_RAW` is ignored

**Cause:** a damaged or incomplete FASTQ file (a truncated download, a broken gzip stream). Without MD5 sums in the samplesheet, such a file can pass the first step (`PREPARE_READS`) unnoticed. FastQC then fails on it, and because FastQC only feeds the report, the run goes on and the log shows `FASTQC_RAW ... Ignored`. The damaged reads still enter the analysis.

This happened with 3 of 76 files of PRJEB19090 downloaded from ENA (one corrupt record, one cut-off gzip file, one broken compression block).

**What to do:**
- Test every file before a run: `for f in raw/*.fastq.gz; do gzip -t "$f" || echo "BROKEN: $f"; done`
- Add `md5_1` / `md5_2` to the samplesheet ([usage.md](usage.md#samplesheet)); a wrong MD5 stops the run at the first step.
- Download the broken files again. If ENA's FTP fails, the same runs can be fetched from NCBI SRA (`fasterq-dump --split-files <run>`); SRA files have no ENA MD5, so check them with `gzip -t` and their read counts.
- A `FASTQC_RAW ... Ignored` line in the log is a warning sign: check that sample's files.

### "Samplesheet is missing column(s)", "sample name ... use English letters"

The first line must start with `sample,fastq_1,fastq_2`. Sample names: English letters, digits, `.` `_` `-`, starting with a letter, no `__`. The error gives the line number.

### "characters that cannot be read with the current system language setting"

File names with Turkish letters on a system without a UTF-8 locale. Run `export LANG=C.UTF-8` before Nextflow, or rename the files with English letters.

### "R1 has … reads but R2 has …"

The two files of a pair do not belong together, or one is incomplete. Download them again.

## Few or no MAGs

Check `summary/sample_summary.tsv` first: it shows the read pairs left after each step, the contigs and the bins per sample.

- **Low sequencing depth.** In PRJEB19090, the two samples with fewer than 2 million read pairs gave no MAGs. Species below roughly 5–10× coverage seldom form MAGs. Use the read-based profiles (MetaPhlAn, HUMAnN) for these samples.
- **Few samples.** Multi-sample coverage (`--binning_coverage multi`) is the strongest binning signal, and it helps less with few samples.
- **High host fraction.** `% host` in the summary: a sample that is mostly host DNA leaves few microbial reads.
- **Low-quality bins only.** Bins below the MQ tier (completeness < 50 % or contamination ≥ 10 %) are dropped. `mags/mag_quality.tsv` lists every bin with its CheckM2 values.

## Memory and time

| step | default request | notes |
|---|---|---|
| metaSPAdes | 20 CPUs, 120 GB, 24 h (doubled on retry) | Memory grows with sample complexity. Very deep samples (> ~50 M pairs) may need `--max_memory` above 200 GB. On TRUBA it continues from its last checkpoint after a stop. |
| GTDB-Tk | 20 CPUs, 160 GB, 24 h, no retry | Needs the memory; `--gtdbtk_pplacer_cpus` above 1 adds a lot more. |
| HUMAnN, MetaPhlAn, CheckM2, dRep and other large steps | 20 CPUs, 64 GB, 16 h | [resources.md](resources.md#requests-per-step) lists every step. |

- **`--max_cpus` / `--max_memory`** cap every request. On a workstation they default to the machine itself; a step that needs more than the machine has is reduced to the machine's size and may then run out of memory.
- Real run times: [resources.md](resources.md).

## Databases

- **A step was skipped that should have run.** The log lists the skipped steps at the start ("Steps skipped in this run"). A path that does not exist stops the run instead, with the path in the error.
- **HUMAnN fails in its taxonomic step.** The MetaPhlAn index and the HUMAnN ChocoPhlAn database must match: `mpa_vJun23_CHOCOPhlAnSGB_202403` with HUMAnN 3.9 ([databases.md](databases.md)).
- **GTDB-Tk refuses the reference data.** The GTDB release must be the one for GTDB-Tk 2.8.0 (see the GTDB-Tk installation page). Pass the unpacked folder that contains `taxonomy/`.
- **CheckM2:** pass the `.dmnd` file itself, not its folder.

## Steps that report zero instead of failing

These are expected and do not stop the run:
- **MaxBin2** "too few marker genes": 0 bins from MaxBin2 for that sample.
- **DAS Tool**: no bin reaches the score threshold, so 0 bins for that sample.
- **FastQC** failing twice: the report for that stage is missing; see [the first input problem](#a-sample-fails-early-or-fastqc_raw-is-ignored).
- **Without geNomad**, the plasmid/virus columns of the summary say `NA` (not analysed), not 0.
