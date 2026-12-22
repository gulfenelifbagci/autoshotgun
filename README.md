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
reads       join runs (MD5 + R1/R2 count check) ─ FastQC ─ Trimmomatic ─ FastQC ─ host removal (minimap2) ─ FastQC
read-based  MetaPhlAn 4 (species) ─ HUMAnN 3 (gene families, pathways, KEGG Orthology)
assembly    metaSPAdes per sample ─ metaQUAST ─ contigs ≥ 2 kb
binning     every sample's reads on every assembly (bowtie2) ─ MetaBAT2 + MaxBin2 + CONCOCT ─ DAS Tool
MAGs        CheckM2 ─ MIMAG tiers (HQ/MQ) ─ GTDB-Tk ─ dRep (95 % ANI species) ─ CoverM ─ marker-gene tree (IQ-TREE)
            ─ AMRFinderPlus (+ species point mutations) ─ dbCAN (optional)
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

# 3. run (databases: docs/databases.md)
nextflow run main.nf -profile singularity -params-file my_params.yaml -resume
```

[`assets/params_example.yaml`](assets/params_example.yaml) is a parameter file with every database; copy it and change the paths.
On TRUBA, follow [docs/truba.md](docs/truba.md).

## Documentation

| | |
|---|---|
| [Usage](docs/usage.md) | samplesheet, parameters, profiles, resuming a run |
| [Databases](docs/databases.md) | what to download for each step, sizes, commands |
| [Output](docs/output.md) | every output folder and table, step by step |
| [Methods](docs/methods.md) | the settings used in every run and why; a methods paragraph for your paper; scope and limitations |
| [Resources](docs/resources.md) | CPU, memory and run time on real data |
| [Troubleshooting](docs/troubleshooting.md) | common errors and what to do |
| [Running on TRUBA](docs/truba.md) | setup, keeping a run alive, queues |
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
```

Details in [CONTRIBUTING.md](CONTRIBUTING.md).

## Citation

If you use autoshotgun, please cite it ([CITATION.cff](CITATION.cff)) together with the tools it runs: [CITATIONS.md](CITATIONS.md).

## License

[MIT](LICENSE)
