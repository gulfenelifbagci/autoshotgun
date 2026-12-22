# Resources

What a run needs, from real runs. Add your own runs to the table below: run time depends far more on the data (depth, complexity, number of samples) than on the pipeline.

## Measured runs

| data | where | profile | run | time |
|---|---|---|---|---|
| test data: 3 samples (one in two runs), 3 genomes + host | TRUBA | `test,truba,singularity` | full test | 16 min |
| PRJEB19090: 15 healthy individuals, 38 runs | TRUBA | `truba,singularity` | stage A, read-based only (`--skip_assembly`) | 4 h 3 min |
| | | | stage B, full run with `-resume` (stage A's steps reused) | 4 h 51 min |

The PRJEB19090 run finished with no failed tasks and gave 92 MAGs (56 HQ, 36 MQ). Two samples with fewer than 2 million read pairs gave no MAGs.

Every run writes `pipeline_info/trace.tsv` (CPU, memory and time of every task) and `pipeline_info/report.html`; send those when you add a row here.

## Requests per step

Defaults from `nextflow.config`. A failed step is retried once with twice the memory and time. `--max_cpus`, `--max_memory` and `--max_time` cap every request.

| label | CPUs | memory | time | steps |
|---|---|---|---|---|
| `process_single` | 1 | 2 GB | 4 h | contig filter, MAG tiers, MetaPhlAn merge, Prodigal on contigs, summary, software versions, MultiQC |
| `process_low` | 4 | 8 GB | 4 h | joining runs, FastQC, Trimmomatic, HUMAnN join, contig depth, CARD database |
| `process_medium` | 8 | 32 GB | 8 h | minimap2 index, Bowtie2, metaQUAST, MetaBAT2, MaxBin2, CONCOCT, DAS Tool, CoverM, Prodigal on MAGs, AMRFinderPlus, CARD search |
| `process_high` | 20 | 64 GB | 16 h | host removal, MetaPhlAn, HUMAnN, CheckM2, dRep, IQ-TREE, geNomad, dbCAN |
| `process_high_memory` | 20 | 120 GB | 24 h | metaSPAdes |
| GTDB-Tk (set by name, overrides the label) | 20 | 160 GB | 24 h | GTDB-Tk classify and align; no retry |

The label of each step is in its module file (`modules/local/<tool>.nf`). On TRUBA, `-profile truba` replaces these with TRUBA's job sizes (56 cores, 110 GB per job): [truba.md](truba.md#4-queues-and-resources-set-by--profile-truba).

## Disk

- **Databases:** about 180 GB for all of them, most of it GTDB-Tk (110 GB). Sizes per database: [databases.md](databases.md).
- **`work/`** holds every intermediate file (joined and trimmed reads, BAM files, assemblies) and is much larger than the results. Keep it until you have checked the results (`-resume` needs it), then delete it.
- **Containers:** the Singularity images are downloaded once into `NXF_SINGULARITY_CACHEDIR`.
