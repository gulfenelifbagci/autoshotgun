# Outputs

## summary/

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

## Other folders

- **`reads/`**
  - `prepare/<sample>_reads.tsv`: runs, read pairs, number of MD5 sums checked
  - `trimmomatic/*.log`
  - `host_removal/<sample>_host_removal.tsv`
- **`qc/fastqc/{raw,trimmed,clean}/`**: FastQC reports at the three stages
- **`read_based/metaphlan/`**
  - per-sample profiles
  - `merged_abundance_table.txt` (all ranks)
  - `merged_species_table.txt` (species rows only)
- **`read_based/humann/`**
  - per sample: gene families, pathway abundance, pathway coverage
  - `merged/`: all samples joined, in CPM and relative abundance, plus KEGG Orthology tables (`ko_cpm_named.tsv`)
  - `merged/split/`: stratified and unstratified tables
- **`assembly/`**
  - `metaspades/<sample>_contigs.fa.gz` (all contigs) and the SPAdes logs
  - `metaquast/report.tsv`: N50, total length and contigs per sample
  - `contigs_ge2000/`
- **`binning/`**
  - `mapping/`: bowtie2 logs for each assembly × sample pair
  - `depth/`: depth tables
  - one table per binner (contig → bin)
  - `dastool/`: DAS Tool summary per sample
- **`mags/`**
  - `HQ/`, `MQ/`: MAG FASTA files, named `<sample>__<bin>.fa`
  - `mag_quality.tsv`, `checkm2/`
  - `gtdbtk/`
  - `drep/`: `Cdb.csv` (cluster of each MAG), `Wdb.csv` (representatives), `representatives/`
  - `coverm/`
  - `tree/`: `mags_bac120.treefile` (Newick), `tree_note.txt` (model, left-out genomes), and the alignment
  - `genes/`: Prodigal proteins and GFF
  - `amrfinderplus/`, `dbcan/`
- **`contig_args/diamond/`**: raw DIAMOND hits vs CARD per sample
- **`mobile_elements/genomad/`**: plasmid and virus summaries per sample
- **`multiqc/multiqc_report.html`**
  - FastQC at all three stages, Trimmomatic, metaQUAST, bowtie2
  - per-sample summary, MAGs per sample, contig-level ARG locations
  - **Software versions**: every tool, per step
- **`pipeline_info/`**
  - `software_versions.yml`
  - Nextflow report, timeline, trace and DAG
