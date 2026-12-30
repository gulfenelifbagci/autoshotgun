# Usage

- [Before the first run](#before-the-first-run)
- [Samplesheet](#samplesheet)
- [Running the pipeline](#running-the-pipeline)
- [Parameters](#parameters)
- [Profiles](#profiles)
- [Resuming and repeating a run](#resuming-and-repeating-a-run)

## Before the first run

1. **Nextflow ≥ 25.04** (needs Java 17 or newer). Tested with 25.10.4 and 26.10.7.
2. **A software profile:** Docker, Singularity/Apptainer (on clusters) or conda. Every module has a pinned container and a pinned conda environment.
3. **The test run:** `nextflow run main.nf -profile test,docker` (or `test,singularity`). It runs the real tools on a small mock community (3 genomes and a host, 3 samples; no large databases), and took 16 minutes on TRUBA. If it finishes, the pipeline works on your machine.
4. **Databases:** download the ones for the steps you need: [databases.md](databases.md). A step whose database is not given is skipped.

## Samplesheet

A CSV file with one row per sequencing run:

```csv
sample,run,fastq_1,fastq_2,md5_1,md5_2,group
P01,run1,raw/P01_run1_R1.fastq.gz,raw/P01_run1_R2.fastq.gz,<md5 of R1>,<md5 of R2>,control
P01,run2,raw/P01_run2_R1.fastq.gz,raw/P01_run2_R2.fastq.gz,<md5 of R1>,<md5 of R2>,control
P02,run1,raw/P02_run1_R1.fastq.gz,raw/P02_run1_R2.fastq.gz,,,case
```

| column | required | meaning |
|---|---|---|
| `sample` | yes | letters, digits, `.` `_` `-`, starting with a letter; no `__` (it separates sample and bin in MAG names) |
| `fastq_1`, `fastq_2` | yes | R1 / R2 (`.fastq`, `.fq`, optionally `.gz`); absolute, or relative to the samplesheet |
| `run` | no | run name. **Rows with the same `sample` are runs of that sample and are joined** before analysis |
| `md5_1`, `md5_2` | no | MD5 sums (e.g. ENA's `fastq_md5`); checked before anything else |
| any other | no | **your own metadata** (e.g. `group`, `sex`, `age`): one value per sample (later runs of a sample may leave it empty). Added next to `Sample` in the summary tables and the MultiQC sample table |

- Separators: comma, semicolon or tab. Files saved from Excel also work (byte-order mark, quoted values and blank lines are handled).
- After its runs are joined, each sample is checked for matching R1/R2 read counts.
- The order of the rows does not matter: samples are started largest first (total FASTQ size), so the longest assemblies start earliest. The order is printed at the start of the run.
- Example: [assets/samplesheet_example.csv](../assets/samplesheet_example.csv).

**MD5 sums from ENA.** Add them whenever you can: a truncated download otherwise goes unnoticed until a later step fails (see [troubleshooting](troubleshooting.md#a-sample-fails-early-or-fastqc_raw-is-ignored)). The ENA file report gives them:
`https://www.ebi.ac.uk/ena/portal/api/filereport?accession=PRJEB19090&result=read_run&fields=run_accession,fastq_ftp,fastq_md5`.

### A samplesheet from a folder

```bash
nextflow run main.nf --input /path/to/fastq/
```

pairs R1/R2 files by name (`S1_R1.fastq.gz` / `S1_R2.fastq.gz`, `ERR123_1.fastq.gz` / `ERR123_2.fastq.gz`, Illumina `_S1_L001_R1_001` names), writes `samplesheet.csv` in the current folder and stops. The Illumina `_S1_L001` suffix is removed from the sample name, and Turkish letters and accents become plain letters.
**Check the `sample` column before running.** Every file pair gets its own sample name, so two lanes or runs of one library come out as e.g. `X` and `X_2`. Give runs of the same person or specimen the same sample name; they are then joined before analysis.

## Running the pipeline

```bash
nextflow run main.nf -profile singularity -params-file my_params.yaml -resume
```

Set everything in one parameter file: copy [assets/params_example.yaml](../assets/params_example.yaml), which lists every parameter with its default, fill in the paths and the study name, and switch modules on or off (`skip_resistome: true`). Left unchanged it gives the default run. Only the Nextflow options (`-profile`, `-resume`) stay on the command line; a parameter given there overrides the file for that run. Keep the decimals in quotes as in the example: unquoted, YAML gives Nextflow another number type and `-resume` runs those steps again.

At the start, the log lists:
- the samples and which ones were joined from several runs,
- the extra samplesheet columns carried into the summary tables,
- **the steps skipped in this run** and why (a missing database or a switch). Check this list before leaving a long run alone.

Nextflow writes its working files to `work/` and the results to `results/<study>/`, both in the pipeline folder, wherever the input data are. Start Nextflow from the pipeline folder: `-resume` finds a run only when started from the same folder. Each results folder has `pipeline_info/run_info/`, with the command, the parameters, the samplesheet and the pipeline commit of every launch. Keep `work/` until you have checked the results; `-resume` needs it.

## Parameters

### Input and output

| parameter | default | |
|---|---|---|
| `--input` | – | **required**: samplesheet, or a folder of FASTQ files (writes a samplesheet draft) |
| `--study` | – | **required**: name of this study; results go to `results/<study>/` in the pipeline folder, wherever the data are. There is no `--outdir`. |

### Databases

A missing database skips its step. Download commands: [databases.md](databases.md).

| parameter | step |
|---|---|
| `--host_fasta` | host removal (FASTA, may be `.gz`, or a minimap2 `.mmi` index) |
| `--metaphlan_db` | MetaPhlAn species profile (and HUMAnN, which reuses it) |
| `--humann_nucleotide_db`, `--humann_protein_db` | HUMAnN (both needed) |
| `--humann_utility_db` | KEGG Orthology tables from HUMAnN |
| `--checkm2_db` | CheckM2, and every MAG step after binning |
| `--gtdbtk_db` | GTDB-Tk taxonomy and the marker-gene tree |
| `--amrfinder_db` | AMRFinderPlus on the MAGs |
| `--card_db` | CARD search on all contigs |
| `--genomad_db` | plasmid and virus contigs |
| `--dbcan_db` | CAZymes (with `--run_dbcan`) |

### Modules

Each analysis module can be switched off on its own; its database is then not needed. A module whose database is not given is skipped too.

| parameter | default | switches off |
|---|---|---|
| `--skip_host_removal` | `false` | host read removal: reads are not from a host, or host reads were already removed |
| `--skip_phix` | `false` | removal of the PhiX174 control library; it is removed in the same pass as the host |
| `--trimmer` | `fastp` | `fastp` or `trimmomatic` (to repeat a study run before fastp was the default) |
| `--assembler` | `metaspades` | `metaspades` or `megahit` (much faster and lighter, shorter contigs) |
| `--run_eggnog` | `false` | eggNOG-mapper on the MAG proteins; needs `--eggnog_db` |
| `--assembly_cpus` | `20` | cores for the assembler; pinned so the same reads give the same contigs on any machine |
| `--pinned_cpus` | `20` | cores for CheckM2, IQ-TREE, dbCAN, CARD, CoverM, DAS Tool, eggNOG-mapper |
| `--card_query_cover` | `70` | least share of a protein that must align for a CARD hit to count |

**For runs you will compare with each other**, use a container profile (`-profile apptainer`, `singularity` or
`docker`). A conda environment names tool versions but does not pin them: the solver can choose different builds on
another day or another machine, and nothing in the output says so. The pipeline warns when a conda profile is used.
Keep file and sample names to English letters, digits and `. _ -`.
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
| `--adapters` | `NexteraPE-PE.fa` | `--trimmer trimmomatic` only: an adapter file name, or a path to your own FASTA. This file holds the Nextera adapters only, not TruSeq (docs/methods.md). |

### Resources

| parameter | default | |
|---|---|---|
| `--max_cpus`, `--max_memory` | the machine running Nextflow | upper limit for one task; a larger request is reduced to the limit |
| `--max_time` | `72.h` | upper time limit for one task |
| `--truba_queue` | `debug` | first TRUBA queue of every step, with `-profile truba`; a step that does not fit is moved to a longer queue ([truba.md](truba.md#4-queues-a-step-that-does-not-fit-on-debug)) |
| `--truba_escalate` | `true` | move a step that SLURM stopped on `debug` (time or memory) to the long queue that starts it first |
| `--truba_long_queues` | `barbun,orfoz,hamsi` | queues compared with `sbatch --test-only` |
| `--truba_queue_shapes` | `barbun:20:9500,hamsi:56:3400,orfoz:56:2170,orfoz:112:2170` | what each long queue requires: `queue:cores per job:most MB per core`; the smallest shape that holds the step's memory is used |

### Fixed analysis settings

Trimming, contig length, binning, MAG tiers, dereplication, abundance and ARG thresholds are parameters too (`nextflow.config`, section "fixed defaults"). Each value and the reason for it is in [methods.md](methods.md#settings-used-in-every-run). Changing one means your results are no longer comparable with other autoshotgun runs; record it in your methods if you do.

## Profiles

Combine one software profile with, optionally, a cluster or test profile: `-profile truba,singularity`.

| profile | |
|---|---|
| `docker`, `singularity`, `apptainer`, `conda` | how the tools are run |
| `truba` | SLURM on TRUBA (cores, memory per CPU, queue limits): [truba.md](truba.md) |
| `test` | small real dataset with real tools (no large databases) |
| `test_stub` | every step wired, no tools or databases; use with `-stub` |

## Resuming and repeating a run

- **`-resume`** continues a stopped or failed run from the last finished step. Run the same command again with `-resume` added.
- **Adding metadata columns** to the samplesheet does not invalidate `-resume`: only the summary tables are made again.
- **What makes a run repeatable:** `pipeline_info/software_versions.yml` (every tool version and database release), your parameter file, and the Nextflow version (set `NXF_VER`, e.g. `export NXF_VER=26.10.7`).
- **Nextflow reports:** `pipeline_info/` also holds the execution report, timeline, trace and DAG of the run.
