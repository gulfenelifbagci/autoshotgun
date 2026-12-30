# autoshotgun

[![CI](https://github.com/gulfenelifbagci/autoshotgun/actions/workflows/ci.yml/badge.svg)](https://github.com/gulfenelifbagci/autoshotgun/actions/workflows/ci.yml)
[![Nextflow](https://img.shields.io/badge/nextflow-%E2%89%A525.04.0-23aa62.svg)](https://www.nextflow.io/)
[![run with docker](https://img.shields.io/badge/run%20with-docker-0db7ed?logo=docker)](https://www.docker.com/)
[![run with singularity](https://img.shields.io/badge/run%20with-singularity-1d355c.svg)](https://sylabs.io/docs/)
[![run with conda](https://img.shields.io/badge/run%20with-conda-3EB049?logo=anaconda)](https://docs.conda.io/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

<img width="5240" height="3360" alt="autoshotgun_metromap" src="https://github.com/user-attachments/assets/2fb13b04-78f8-4f55-a5cc-f94491f09d86" />

**autoshotgun** is a Nextflow pipeline for shotgun metagenomics. It takes raw paired-end Illumina FASTQ files and produces:

- **species and functional profiles** from the reads (MetaPhlAn 4, HUMAnN 3)
- **quality-checked MAGs** with GTDB taxonomy, species clusters, abundance per sample and a phylogenetic tree
- **antimicrobial resistance genes**, both in the MAGs and on every assembled contig, with the contigs that are plasmids or viruses

All of this ends in one table per topic, with one row per MAG, species, gene or sample: [`summary/mag_catalog.tsv`](docs/output.md#summary) is the main result.

Every setting has a fixed, documented default ([why each value](docs/methods.md#settings-used-in-every-run)), and every run records its tool versions and settings, so a run can be repeated and compared with others.

## Pipeline overview

```
reads       join runs (MD5 + R1/R2 count check) ─ FastQC ─ fastp ─ PhiX + host removal (minimap2) ─ FastQC
read-based  MetaPhlAn 4 (species) ─ HUMAnN 3 (gene families, pathways, KEGG Orthology)
assembly    metaSPAdes (or MEGAHIT) per sample ─ metaQUAST ─ contigs ≥ 2 kb
binning     every sample's reads on every assembly (bowtie2) ─ MetaBAT2 + MaxBin2 + CONCOCT ─ DAS Tool
MAGs        CheckM2 ─ MIMAG tiers (HQ/MQ) ─ GTDB-Tk ─ dRep (95 % ANI species) ─ CoverM ─ marker-gene tree (IQ-TREE)
            ─ AMRFinderPlus (+ species point mutations) ─ dbCAN, eggNOG-mapper (optional)
contigs     all contigs: CARD homolog search (ARG in a MAG / unbinned / on a short contig) + geNomad (plasmid / virus)
report      summary tables ─ software versions ─ MultiQC
```

A step whose database is not given is skipped; the skipped steps are listed at the start of the run.

## Quick start

Requirements: Nextflow ≥ 25.04 (Java 17+), and Docker, Singularity/Apptainer or conda.

```bash
# 1. check that the pipeline runs on your machine (small test data, no large databases needed)
nextflow run main.nf -profile test,docker

# 2. write a samplesheet from a folder of FASTQ files, then check its 'sample' column
nextflow run main.nf --input /path/to/fastq/

# 3. copy the parameter file, fill in paths and study name, switch modules on or off; then run
cp assets/params_example.yaml ~/my_params.yaml
nextflow run main.nf -profile singularity -params-file ~/my_params.yaml -resume
```

**Everything about a run is set in one parameter file.** [`assets/params_example.yaml`](assets/params_example.yaml) lists every parameter with its default value: input, study name, which modules run (`skip_...: true` switches one off), databases, TRUBA queues and analysis settings. Left unchanged, it gives the default run; only the paths and the study name are yours. Only the Nextflow options (`-profile`, `-resume`) stay on the command line. A parameter given on the command line overrides the file for that run, and every run copies the parameters it used into its results.
On TRUBA, follow [docs/truba.md](docs/truba.md).

## Where results go

Every run needs a study name: `--study guvercin`. The results **always** go to `results/<study>/` inside the pipeline folder, wherever the input data are and whichever folder Nextflow is started from. Intermediate files go to `work/` in the pipeline folder.

```
autoshotgun/                     this repository
  main.nf, conf/, docs/ ...
  results/
    guvercin/                    --study guvercin
      summary/  mags/  multiqc/ ...
      pipeline_info/
        run_info/<date>_<run>/   how this run was started: command, every parameter, the samplesheet, the pipeline commit
    PRJEB19090/                  another study, kept apart
  work/                          intermediate files of every run (-resume needs them)
```

- **Start Nextflow from the pipeline folder** (`cd autoshotgun`). `-resume` finds a run only when it is started from the same folder again; the pipeline warns otherwise.
- **One study, one name.** Running the same `--study` again replaces its files (`-resume` continues it). A new analysis gets a new name.
- `results/` and `work/` are ignored by git: `git pull` never touches them. `git clean -fdx` deletes them.
- There is no `--outdir`: a run that gives one stops with a message. On TRUBA, clone the pipeline into `/arf/scratch/$USER` (the pipeline warns when it is in the small home folder).

## What you get at the end of a run

Besides the tables in `summary/` and the MultiQC report, every run ends with two reports, as HTML (open in a browser) and Markdown (readable with `less` on a cluster). The pipeline writes them itself; the paths are printed when the run ends.

All three are inside `results/<study>/`.

| report | what it says |
|---|---|
| `summary/results_overview.html` | the results in short tables: reads and assembly per sample, MAGs by quality and phylum, species clusters and their abundance, resistance genes on contigs and in MAGs, plasmids and viruses, CAZymes, read-based profiles. Under each table: the files with the details. |
| `pipeline_info/run_performance.html` | how the run went: wall time; core-hours asked and used, CPU efficiency and peak memory per stage, step and sample; failed attempts; the longest tasks; time waited in the queue. Steps that keep far fewer cores busy than they asked for are marked. |
| `pipeline_info/truba_queue_report.md` | with `-profile truba` only: for each sample, which steps fitted on the `debug` queue, which did not and why, and where they went (see below) |

## Running on TRUBA

Use `-profile truba,singularity`. Setup, keeping a run alive and the details: [docs/truba.md](docs/truba.md).

**Queues.** TRUBA's `debug` queue starts a job at once but stops it after 4 h. `barbun`, `orfoz` and `hamsi` (the "long queues") allow 3 days, but a job waits there until nodes are free, often for days. The pipeline therefore starts **every step on `debug`**, and moves a step to a long queue only when `debug` has proven too small for it:

1. **A failed `debug` job is checked.** It counts as "too small" only if SLURM's own record says so: a `CANCELLED ... DUE TO TIME LIMIT` or out-of-memory line in the job log, the state `TIMEOUT` / `OUT_OF_MEMORY` in `sacct`, or exit status 140 after the job ran its whole 4 h. Any other failure is an ordinary error and is tried once more on `debug`.
2. **Out of memory, but `debug` can give more:** the step runs on `debug` again with twice the memory.
3. **metaSPAdes** continues from its checkpoint. If a 4 h attempt finished at least one more SPAdes stage, it is still progressing and runs on `debug` again (up to 7 times). Only an attempt that finished no new stage (one stage longer than 4 h) sends it to a long queue.
4. **Otherwise the long queues are compared.** The pipeline asks SLURM (`sbatch --test-only`, which submits nothing) when a job of the right shape would start on each long queue, and sends the step to the one that would start it first. Each queue gets the request it requires: 20 cores per job on `barbun`, 56 on `hamsi`, 56 or 112 on `orfoz`, with enough memory and time. SLURM's estimates are pessimistic, so they are used to compare queues, not as a promise.
5. With `-resume`, a step already proven too small for `debug` skips `debug` and goes straight to a long queue.

Every decision is printed when it is made (`WARN: [METASPADES BYH2] attempt 2 on debug stopped by the time limit ...`) and kept in `pipeline_info/truba_queue_report.md`.

**Job sizes.** On `debug` each step asks for the cores it really keeps busy and the memory it needs, measured on a 14-sample run (table in `conf/truba.config`). TRUBA warns users whose jobs keep far fewer cores busy than they asked for; in that run, with 56 cores for every step, Trimmomatic used 2.6 and FastQC 2.

**Limits.** TRUBA allows 100 submitted jobs per user and 40 running per user on `debug` and `barbun`. The pipeline keeps at most 40 jobs submitted, and at the start of a run warns if your other jobs leave too little room.

## Parameters

Set them in your parameter file (a copy of [`assets/params_example.yaml`](assets/params_example.yaml), which lists all of them with their defaults) and run with `-params-file my_params.yaml`. The same name works on the command line (`--skip_tree true`) and then overrides the file for that run. More detail: [docs/usage.md](docs/usage.md#parameters).

**Input and output**

| parameter | default | meaning |
|---|---|---|
| `--input` | – | **required**: samplesheet (CSV), or a folder of FASTQ files: then the pipeline only writes a samplesheet draft to check |
| `--study` | – | **required**: name of this study (letters, digits, `.` `_` `-`). Results go to `results/<study>/` in the pipeline folder (see "Where results go") |

**Databases.** A database that is not given skips its step; the skipped steps are listed at the start. How to download each: [docs/databases.md](docs/databases.md).

| parameter | used by |
|---|---|
| `--host_fasta` | host read removal: host genome FASTA (may be `.gz`) or a minimap2 index (`.mmi`) |
| `--metaphlan_db` | MetaPhlAn species profile (HUMAnN reuses it) |
| `--metaphlan_index` | name of the MetaPhlAn index (default `mpa_vJun23_CHOCOPhlAnSGB_202403`, the one HUMAnN 3.9 needs) |
| `--humann_nucleotide_db`, `--humann_protein_db` | HUMAnN (both needed) |
| `--humann_utility_db` | KEGG Orthology tables from HUMAnN. **Without it no KEGG/KO table is written at all** — HUMAnN alone gives gene families and MetaCyc pathways, and the KO table needs this mapping folder (3 GB). |
| `--checkm2_db` | CheckM2, and with it every MAG step after binning |
| `--gtdbtk_db` | GTDB-Tk taxonomy and the MAG tree |
| `--amrfinder_db` | AMRFinderPlus on the MAGs |
| `--card_db` | CARD resistance gene search on all contigs |
| `--genomad_db` | plasmid and virus contigs |
| `--dbcan_db` | CAZymes (with `--run_dbcan`) |
| `--eggnog_db` | eggNOG-mapper on the MAG proteins (with `--run_eggnog`): COG, GO, EC and, at genome level, KEGG pathways and modules. About 50 GB. |
| `--contaminant_fasta` | further sequences to remove together with the host (other spike-ins, a vector). PhiX174 ships with the pipeline and needs no download. |

**Switches that choose a tool.**

| parameter | default | meaning |
|---|---|---|
| `--trimmer` | `fastp` | `fastp` reads the adapter off the overlap of the two reads, so no adapter file is needed, and it trims the poly-G tails two-colour chemistry (NovaSeq, NextSeq) writes. `trimmomatic` keeps the old behaviour, to repeat a study that was run with it. |
| `--assembler` | `metaspades` | `megahit` is much faster and needs far less memory, at the cost of shorter contigs. Reach for it when a sample does not fit in the memory a queue will give (on TRUBA the ceiling is 243 GB), when many samples need a quick first look, or when speed and memory matter more than contig length. Do not mix the two assemblers inside one study: the assemblies are not comparable. |
| `--skip_phix` | `false` | PhiX174 is the control library Illumina adds to most runs. It is removed in the same mapping pass as the host, and the two are counted separately in `sample_summary.tsv`. Only this spike-in is removed; phages that are part of the community are kept and labelled by geNomad. |

## Getting the same answer twice

Run the same data twice and the MAG counts may not match to the last genome. That is the tools, not a fault in the
pipeline: metaSPAdes, CheckM2, IQ-TREE and DIAMOND can all give a slightly different answer when they are given a
different number of cores, and the HQ/MQ boundary is a hard line that a MAG sitting at 89.9 % completeness can cross
either way. What the pipeline does is remove every cause it can control.

| | |
|---|---|
| `--assembly_cpus` (20) and `--pinned_cpus` (20) | The steps whose result depends on the core count always get the same number, whatever the machine has. On TRUBA the pin survives a move to another queue, so an assembly is never finished partly at one core count and partly at another. |
| metaSPAdes checkpoints | The stamp of a stopped assembly records the core count; if it changed, the assembly starts again instead of continuing into a mixture. |
| `LC_ALL=C` | File lists and `sort` order the same way on every machine, whatever language the cluster is set to. |
| Fixed seeds | MetaBAT2, CONCOCT and IQ-TREE are given `--seed 42`. |
| Sorted inputs | Table merges take their files in sample order, so columns do not move between runs. |
| One written rule for the best CARD hit | Bit score, then e-value, then accession (`docs/methods.md`), instead of letting DIAMOND decide. |
| `run_info/` | Records the machine, the core counts, the profile and every database version, so two runs that disagree can be compared. |

Two things are left to you. Use a container profile (`-profile apptainer`, `singularity` or `docker`) for runs you
intend to compare: conda only names versions and can resolve different builds on a different day. And keep file and
sample names to English letters, digits and `. _ -`; other characters depend on the system's language setting.

**Modules.** Every analysis module can be switched off on its own; its database is then not needed. Someone who does not study antibiotic resistance, for example, runs with `--skip_resistome` and downloads neither CARD nor AMRFinderPlus. A module whose database is not given is skipped as well. The skipped modules, and why, are listed at the start of every run.

| parameter | default | switches off |
|---|---|---|
| `--skip_host_removal` | `false` | host read removal: reads are not from a host, or host reads were already removed |
| `--skip_metaphlan` | `false` | MetaPhlAn species profile, and HUMAnN (which needs it) |
| `--skip_humann` | `false` | HUMAnN gene families and pathways |
| `--skip_assembly` | `false` | assembly and everything built on it: read-based analysis only |
| `--skip_mags` | `false` | binning and every MAG step (CheckM2, GTDB-Tk, dRep, CoverM, tree, AMRFinderPlus, dbCAN); contig-level ARGs and mobile elements still run |
| `--skip_taxonomy` | `false` | GTDB-Tk taxonomy of the MAGs, and the tree |
| `--skip_tree` | `false` | the MAG tree (IQ-TREE) only |
| `--skip_resistome` | `false` | antibiotic resistance genes: CARD on all contigs and AMRFinderPlus on the MAGs |
| `--skip_mobile_elements` | `false` | plasmid and virus contigs (geNomad) |
| `--run_dbcan` | `false` | CAZymes of the MAGs: off unless asked for (needs `--dbcan_db`) |
| `--binning_coverage` | `multi` | `multi`: every sample's reads mapped to every assembly (more and better MAGs; work grows with samples²); `single`: each sample's own reads only |

**TRUBA** (with `-profile truba`; see "Running on TRUBA" above)

| parameter | default | meaning |
|---|---|---|
| `--truba_queue` | `debug` | the queue every step starts on. `barbun`, `hamsi` or `orfoz`: every step runs on that queue (24 h per job, doubled on a retry), with no comparison of queues |
| `--truba_escalate` | `true` | `true`: a step that SLURM proves too big for `debug` is moved to a long queue. `false`: no step ever goes to a long queue; a step that does not fit on `debug` stops the run, with the reason in the log. Use `false` when nothing may wait in a long queue. |
| `--truba_long_queues` | `barbun,orfoz,hamsi` | the long queues compared when a step has to leave `debug`. `barbun` alone: only barbun is used |
| `--truba_queue_shapes` | `barbun:20:9500,hamsi:56:3400,orfoz:56:2170,orfoz:112:2170` | what each long queue requires: `queue:cores per job:most memory per core (MB)`. `barbun:20:9500` means a barbun job asks for 20 cores and can have up to 20 × 9500 MB = 190 GB. The smallest shape that holds the step's memory is used. Change it only if TRUBA's rules change. |

**Resources**

| parameter | default | meaning |
|---|---|---|
| `--max_cpus`, `--max_memory` | the machine running Nextflow; with `-profile truba`: 112 cores, 243 GB | the most one task may ask for; a larger request is lowered to it. With `-profile truba` leave them unset: a lower value would cut long-queue requests back |
| `--max_time` | `72.h` | the longest one task may ask for |

**Fixed analysis settings.** These are parameters too, but changing one changes what counts as a MAG, an ARG or a species, so record it in your methods. Why each value: [docs/methods.md](docs/methods.md#settings-used-in-every-run).

| parameter | default | meaning |
|---|---|---|
| `--fastp_quality` | `15` | a base below this quality counts as unqualified |
| `--fastp_min_len` | `36` | drop reads shorter than this after trimming (and their pair) |
| `--fastp_cut_window`, `--fastp_cut_quality` | `4`, `15` | cut from the 3' end once the mean quality of 4 bases drops below 15 |
| `--adapters` | `NexteraPE-PE.fa` | `--trimmer trimmomatic` only: adapter file name, or a path to your own FASTA |
| `--trim_illuminaclip` | `2:30:10` | `--trimmer trimmomatic` only: ILLUMINACLIP (seed mismatches : palindrome : simple clip threshold) |
| `--trim_leading`, `--trim_trailing` | `3`, `3` | `--trimmer trimmomatic` only: cut bases below this quality from the start / end of a read |
| `--trim_slidingwindow` | `4:15` | `--trimmer trimmomatic` only: cut once the mean quality of 4 bases drops below 15 |
| `--trim_minlen` | `36` | `--trimmer trimmomatic` only: drop reads shorter than this |
| `--min_contig_len` | `2000` | shortest contig used for binning (see below) |
| `--assembly_cpus` | `20` | cores for metaSPAdes / MEGAHIT; fixed so the same reads give the same assembly |
| `--pinned_cpus` | `20` | cores for CheckM2, IQ-TREE, dbCAN, CARD, CoverM, DAS Tool, eggNOG-mapper |
| `--card_query_cover` | `70` | least share of the protein that must align for a CARD hit to count |

### Why contigs shorter than 2000 bp are left out of binning

Binning tools group contigs by tetranucleotide composition and by coverage across samples. Both signals need length:
a short contig's composition is mostly noise, and its coverage rests on few reads. Every binning tool therefore has a
length cut-off, and the published ones sit between 1000 and 2500 bp.

The pipeline applies **one** cut-off, `--min_contig_len`, with `seqkit seq -m` before the reads are mapped back for
coverage, so all three binners see exactly the same contigs. That matters because DAS Tool reconciles their three
answers: if MetaBAT2 were given a stricter cut-off than MaxBin2 and CONCOCT, DAS Tool would be comparing bins built
from different contig sets. nf-core/mag moved to this same single-filter design for that reason and sets MetaBAT2 to
its floor so it does not filter a second time. `--metabat_min_contig` should likewise never be set above
`--min_contig_len`.

Where 2000 comes from: MaxBin2's own minimum is 1000 bp. MetaBAT2 refuses anything under 1500 bp, defaults to 2500 bp
for its primary pass and afterwards recruits contigs down to 1000 bp into existing bins when coverage data are given.
CONCOCT states no minimum. nf-core/mag uses 1500 bp. 2000 bp sits inside that band. Lowering it recovers more sequence
but makes bins less pure; raising it does the opposite. Set it once per study and keep it for every sample.

Known limitation: because the filter runs before mapping, MetaBAT2 never sees the 1000-2000 bp contigs it could
otherwise have recruited into bins.
| `--genomad_min_len` | `0` | `0` gives geNomad every contig. geNomad already guards itself below 2.5 kb (it demands a virus hallmark gene), so raising this only saves time — and it costs the plasmid/virus call of the short contigs most ARGs sit on. |
| `--metabat_min_contig` | `2000` | shortest contig MetaBAT2 uses |
| `--concoct_chunk` | `10000` | CONCOCT cuts contigs into pieces of this length |
| `--dastool_score` | `0.5` | DAS Tool score threshold for keeping a bin |
| `--hq_completeness`, `--hq_contamination` | `90`, `5` | high-quality MAG: completeness > 90 % and contamination < 5 % (MIMAG) |
| `--mq_completeness`, `--mq_contamination` | `50`, `10` | medium-quality MAG: completeness ≥ 50 % and contamination < 10 % (MIMAG) |
| `--drep_ani` | `0.95` | ANI for one species cluster (dRep) |
| `--coverm_min_identity`, `--coverm_min_aligned` | `95`, `75` | a read counts for a MAG's abundance at ≥ 95 % identity over ≥ 75 % of its length |
| `--card_identity`, `--card_evalue` | `70`, `1e-5` | thresholds of a CARD hit on the contigs |
| `--card_whole_gene` | `80` | % of the CARD protein a hit must cover to count as a whole gene |
| `--gtdbtk_pplacer_cpus` | `1` | pplacer threads in GTDB-Tk; each one adds a lot of memory |
| `--seed` | `42` | random seed of MetaBAT2 and CONCOCT, so a run gives the same bins again |

**Other**

| parameter | default | meaning |
|---|---|---|
| `--publish_dir_mode` | `copy` | how results are put in `results/<study>/` (`copy`, `symlink`, ...) |
| `--help` | `false` | print the help and stop |

## Documentation

| | |
|---|---|
| [Usage](docs/usage.md) | samplesheet, parameters, profiles, resuming a run |
| [Databases](docs/databases.md) | what to download for each step, sizes, commands |
| [Output](docs/output.md) | every output folder and table, step by step |
| [Methods](docs/methods.md) | the settings used in every run and why; a methods paragraph for your paper; scope and limitations |
| [Resources](docs/resources.md) | CPU, memory and run time on real data |
| [Troubleshooting](docs/troubleshooting.md) | common errors and what to do |
| [Running on TRUBA](docs/truba.md) | setup, keeping a run alive, queue choice, job sizes |
| [Contributing](CONTRIBUTING.md) | repository layout, adding a step, tests |

## Repository layout

```
main.nf                      entry point: reads the samplesheet, starts the workflow
workflows/autoshotgun.nf     the whole pipeline, one subworkflow per stage
subworkflows/local/          read_preparation, read_profiling, assembly, binning, mag_analysis, contig_annotation
modules/local/               one process per tool, each with a pinned container and conda environment
bin/                         Python helpers (MAG tiers, summary tables, software versions)
conf/                        test, test_stub and TRUBA profiles
assets/                      example samplesheet and parameter file, MultiQC config
docs/                        documentation
tests/                       test data (real tools) and stub data (wiring only)
truba/                       helper script for long runs on TRUBA
lib/                         TRUBA queue choice for -profile truba (lib/TrubaQueue.groovy)
results/<study>/             the results of each study (not in git; see "Where results go")
work/                        intermediate files (not in git)
```

Details in [CONTRIBUTING.md](CONTRIBUTING.md).

## Citation

If you use autoshotgun, please cite it ([CITATION.cff](CITATION.cff)) together with the tools it runs: [CITATIONS.md](CITATIONS.md).

## License

[MIT](LICENSE)
