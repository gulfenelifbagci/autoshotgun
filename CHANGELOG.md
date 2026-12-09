# Changelog

## Unreleased

Tested on TRUBA: `-profile test,truba,singularity` runs to the end (16 min).

- TRUBA: SLURM job names contain only letters, digits and `_ . -` (TRUBA's sbatch refused names like `nf-PREPARE_READS_(T2)`).
- `--max_cpus` / `--max_memory` from a profile are now used. They were read before the profiles, so the limits came from the machine running Nextflow.
- Test profile: no fixed 6 GB for metaSPAdes, so `-profile test,truba` gets truba's 110 GB (metaSPAdes ran out of memory with 56 threads).
- Nextflow 26: per-sample output folders (HUMAnN, bowtie2 logs) are set as closures; 26.10.7 refused the old form.
- CI: lint and the stub run on Nextflow 25.10.4 and 26.10.7.
- docs/truba.md: Java module, Nextflow install and version, `screen` vs. a SLURM job for Nextflow, lock errors, queues.

## v0.1.0 (2026-12-09)

First version: reads → host removal → MetaPhlAn/HUMAnN → metaSPAdes → multi-sample binning (MetaBAT2, MaxBin2, CONCOCT, DAS Tool)
→ CheckM2 → GTDB-Tk → dRep → CoverM → IQ-TREE → AMRFinderPlus → contig-level CARD + geNomad → dbCAN (optional) → summary tables, MultiQC.
Profiles: docker, singularity, apptainer, conda, truba, test, test_stub. CI: lint, stub, small real test.
