# Output

Everything is written to `results/<study>/` in the pipeline folder (`--study`; README "Where results go"). Start with the [summary tables](#summary); the other folders hold the output of each step, in the order the pipeline runs them.

```
results/<study>/
  summary/          the main tables: one row per MAG, species, gene or sample        ← start here
  multiqc/          multiqc_report.html: QC of every step, MAGs per sample, ARG locations, software versions
  reads/            read preparation: joined runs, trimming, host removal
  qc/fastqc/        FastQC at three stages
  read_based/       MetaPhlAn and HUMAnN profiles
  assembly/         metaSPAdes contigs, metaQUAST
  binning/          read mapping, depths, bins of each binner, DAS Tool
  mags/             HQ/MQ MAGs and everything computed on them
  contig_args/      CARD hits on all contigs
  mobile_elements/  geNomad plasmids and viruses
  pipeline_info/    software versions, Nextflow reports, run_performance.html; run_info/: how each launch was started
```

Two reports are written at the end of every run, as HTML (open in a browser) and Markdown (readable with `less` on the cluster):

- **`summary/results_overview.html`**: what came out, in short tables: reads and assembly per sample, MAGs by quality and phylum, species clusters and their abundance, resistance genes on contigs and in MAGs, plasmids and viruses, CAZymes, read-based profiles. Under each table, the files that hold the details.
- **`pipeline_info/run_performance.html`**: how the run went: wall time, core-hours asked and used and CPU efficiency per stage, step and sample, peak memory, failed attempts, the longest tasks, time waited in the queue. Steps that keep much less busy than they asked for are marked (TRUBA warns about such jobs).

Folders of skipped steps are not created.

## Summary

`summary/` joins the results of all steps into tab-separated tables.

Extra samplesheet columns (e.g. `group`, `sex`, `age`) appear right after `Sample` in every table below that has a `Sample` column, so the tables can be filtered or grouped by them directly.

| file | one row per | columns |
|---|---|---|
| `sample_summary.tsv` | sample | runs joined, read pairs (raw, after trimming, after host removal), % host, contigs, contigs ≥ 2 kb, DAS Tool bins, HQ and MQ MAGs |
| `mag_catalog.tsv` | HQ/MQ MAG | CheckM2 completeness, contamination, size, N50, GC; GTDB ranks and species (`Novel_species = yes`: no GTDB species within 95 % ANI); dRep cluster and whether this MAG represents it; AMRFinderPlus genes and drug classes; stress and virulence counts; contigs called plasmid or virus by geNomad; CAZymes (with `--run_dbcan`) |
| `species_clusters.tsv` | species cluster (dRep, 95 % ANI) | representative, number of MAGs and samples, GTDB species, and whether all members share one GTDB species (`NO: …` flags clusters to check by hand) |
| `species_abundance.tsv` | species representative | relative abundance (%) per sample (CoverM). The `unmapped` row is the share of reads in no representative. |
| `amr_mag_hits.tsv` | AMRFinderPlus hit | sample, MAG, tier, species, gene, class, method, identity, coverage, contig |
| `card_hits.tsv` | protein hit vs CARD (all contigs) | gene, ARO, identity, % of the CARD protein covered, `Whole_gene` (≥ 80 %), gene family, drug class, mechanism; **`Location`**: `in_MAG` (in an HQ/MQ MAG), `unbinned` (contig ≥ 2 kb in no MAG), `short_contig` (< 2 kb, never binned); the MAG and its species; `Mobile_element` (plasmid / virus by geNomad) |
| `cazymes_per_mag.tsv` | MAG | CAZyme counts per class (GH, GT, PL, CE, AA, CBM) |

## MultiQC report

`multiqc/multiqc_report.html`, one page for the whole run:
- FastQC before and after cleaning, fastp (or Trimmomatic), metaQUAST, Bowtie2
- the per-sample summary (with your samplesheet metadata columns), MAGs per sample, where the ARGs found on contigs are (in a MAG, unbinned, on a short contig)
- **Software versions**: every tool, per step

## Read preparation

*Subworkflow `READ_PREPARATION`.*

- **`reads/prepare/<sample>_reads.tsv`**: runs joined, read pairs, number of MD5 sums checked
- **`reads/fastp/<sample>_fastp.{json,html}`**: fastp report per sample, before and after trimming (`reads/trimmomatic/*.log` with `--trimmer trimmomatic`)
- **`reads/host_removal/<sample>_host_removal.tsv`**: read pairs before and after cleaning, % removed, and the reads that mapped to PhiX and to the host counted apart
- **`host_index/host.mmi`**: the minimap2 index built from `--host_fasta`. Pass this file as `--host_fasta` in later runs to skip building it again.
- **`qc/fastqc/{raw,trimmed,clean}/`**: FastQC reports after joining runs, after trimming and after host removal. `clean` is what every later step uses.

## Read-based profiles

*Subworkflow `READ_PROFILING`. Needs `--metaphlan_db` (and the HUMAnN databases for HUMAnN).*

- **`read_based/metaphlan/`**
  - one profile per sample
  - `merged_abundance_table.txt`: all samples, all ranks
  - `merged_species_table.txt`: species rows only
- **`read_based/humann/`**
  - per sample: gene families, pathway abundance, pathway coverage
  - `merged/`: all samples joined, in CPM and relative abundance, plus KEGG Orthology tables (`ko_cpm_named.tsv`, with `--humann_utility_db`)
  - `merged/split/`: stratified (per species) and unstratified tables

## Assembly

*Subworkflow `ASSEMBLY`. Skipped with `--skip_assembly`.*

- **`assembly/metaspades/<sample>_contigs.fa.gz`**: all contigs, and the SPAdes logs
- **`assembly/metaquast/report.tsv`**: N50, total length and number of contigs per sample
- **`assembly/contigs_ge2000/`**: contigs ≥ 2 kb, the input of binning

## Binning

*Subworkflow `BINNING`.*

- **`binning/mapping/`**: Bowtie2 logs for each assembly × sample pair (with `--binning_coverage multi`, every sample on every assembly)
- **`binning/depth/`**: contig depth tables
- **`binning/metabat2/`, `binning/maxbin2/`, `binning/concoct/`**: one table per binner (contig → bin)
- **`binning/dastool/`**: DAS Tool summary per sample: the bins kept from the three binners

## MAGs

*Subworkflow `MAG_ANALYSIS`. Needs `--checkm2_db`; GTDB-Tk, AMRFinderPlus and dbCAN need their own databases.*

- **`mags/HQ/`, `mags/MQ/`**: MAG FASTA files, named `<sample>__<bin>.fa`
- **`mags/mag_quality.tsv`**, **`mags/checkm2/`**: CheckM2 completeness and contamination of every bin, and its tier
- **`mags/gtdbtk/`**: GTDB-Tk classification
- **`mags/drep/`**: `Cdb.csv` (species cluster of each MAG), `Wdb.csv` (representatives), `representatives/` (their FASTA files)
- **`mags/coverm/`**: abundance of each representative in each sample
- **`mags/tree/`**: `mags_bac120.treefile` (Newick), `tree_note.txt` (model chosen, genomes left out), and the alignment
- **`mags/genes/`**: Prodigal proteins and GFF of every MAG
- **`mags/amrfinderplus/`**: AMRFinderPlus results per MAG
- **`mags/dbcan/`**: CAZymes per MAG (with `--run_dbcan`)

## Resistance genes and mobile elements on all contigs

*Subworkflow `CONTIG_ANNOTATION`.*

- **`contig_args/diamond/`**: raw DIAMOND hits against CARD, per sample. The summary table `card_hits.tsv` adds where each hit is.
- **`mobile_elements/genomad/`**: plasmid and virus summaries per sample

## Pipeline information

- **`pipeline_info/software_versions.yml`**: every tool version, per step, and the CheckM2, GTDB, AMRFinderPlus and CARD releases
- **`pipeline_info/run_performance.html`** (and `.md`): see the top of this page
- **`pipeline_info/truba_queue_report.md`** (with `-profile truba`): which steps fitted on TRUBA's `debug` queue and where the others went ([truba.md](truba.md#4-queues-a-step-that-does-not-fit-on-debug))
- **`pipeline_info/report.html`, `timeline.html`, `trace.tsv`, `dag.html`**: Nextflow's execution report, timeline, per-task trace (CPU, memory, time) and the workflow graph
