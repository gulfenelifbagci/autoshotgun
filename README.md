# autoshotgun

[![CI](https://github.com/gulfenelifbagci/autoshotgun/actions/workflows/ci.yml/badge.svg)](https://github.com/gulfenelifbagci/autoshotgun/actions/workflows/ci.yml)
[![Nextflow](https://img.shields.io/badge/nextflow-%E2%89%A525.04.0-23aa62.svg)](https://www.nextflow.io/)
[![run with docker](https://img.shields.io/badge/run%20with-docker-0db7ed?logo=docker)](https://www.docker.com/)
[![run with singularity](https://img.shields.io/badge/run%20with-singularity-1d355c.svg)](https://sylabs.io/docs/)
[![run with conda](https://img.shields.io/badge/run%20with-conda-3EB049?logo=anaconda)](https://docs.conda.io/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

<img width="5240" height="3360" alt="autoshotgun_metromap" src="https://github.com/user-attachments/assets/2fb13b04-78f8-4f55-a5cc-f94491f09d86" />

One fixed shotgun metagenomics workflow: from raw paired-end Illumina FASTQ to species profiles,
functional profiles, quality-checked MAGs, their abundance and phylogeny, and antimicrobial resistance genes:
both in the MAGs and on every assembled contig.

Every setting has a fixed default that is explained below ("Settings used in every run"). You give the samplesheet and the databases.
Every run records its tool versions and settings, so it can be repeated.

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

## Quick start

```bash
# 1. a samplesheet from a folder of FASTQ files (pairs R1/R2 by name, writes samplesheet.csv and stops)
nextflow run main.nf --input /path/to/fastq/

# 2. check samplesheet.csv (runs of one sample get the same sample name), then run
nextflow run main.nf -profile singularity \
    --input samplesheet.csv --outdir results \
    --host_fasta   db/GRCh38.fa.gz \
    --metaphlan_db db/metaphlan --humann_nucleotide_db db/humann/chocophlan --humann_protein_db db/humann/uniref \
    --humann_utility_db db/humann/utility_mapping \
    --checkm2_db   db/checkm2/uniref100.KO.1.dmnd --gtdbtk_db db/gtdbtk \
    --amrfinder_db db/amrfinderplus/latest --card_db db/card --genomad_db db/genomad_db
```

A step whose database is not given is skipped. The steps skipped are listed at the start of the run.
How to download each database: [docs/databases.md](docs/databases.md). What each output file contains: [docs/output.md](docs/output.md).

Profiles: `docker`, `singularity`, `apptainer`, `conda` (software), `truba` (SLURM on TRUBA), `test`, `test_stub`.
Every module has a pinned container (Docker and Singularity/Apptainer) and a pinned conda environment.

## Input

| column | required | meaning |
|---|---|---|
| `sample` | yes | letters, digits, `.` `_` `-`, starting with a letter; no `__` |
| `fastq_1`, `fastq_2` | yes | R1 / R2 (`.fastq`, `.fq`, optionally `.gz`); absolute, or relative to the samplesheet |
| `run` | no | run name; **rows with the same `sample` are runs of that sample and are joined** before analysis |
| `md5_1`, `md5_2` | no | MD5 sums (e.g. from ENA); checked before anything else |
| any other | no | **your own metadata** (e.g. `group`, `sex`, `age`): one value per sample (runs of a sample may leave it empty after the first), added next to `Sample` in the summary tables and the MultiQC sample table |

The samplesheet may use comma, semicolon or tab as separator. Files saved from Excel also work: the byte-order mark (BOM), quoted values and blank lines are handled.
Each sample is checked for matching R1/R2 read counts after its runs are joined.
Example: [assets/samplesheet_example.csv](assets/samplesheet_example.csv).

## Parameters

Parameters can be given on the command line or collected in a YAML file passed with `-params-file`. Example with every database: [assets/params_example.yaml](assets/params_example.yaml).

| parameter | default | |
|---|---|---|
| `--input` | – | samplesheet, or a folder of FASTQ files (writes a samplesheet draft) |
| `--outdir` | `results` | |
| `--host_fasta` … `--dbcan_db` | – | databases, see above; a missing database skips its step |
| `--skip_host_removal` | false | reads are not from a host, or host reads were already removed |
| `--skip_assembly` | false | read-based analysis only |
| `--binning_coverage` | `multi` | `multi`: every sample's reads on every assembly; `single`: own reads only |
| `--run_dbcan` | false | CAZymes of the MAGs (needs `--dbcan_db`) |
| `--max_cpus`, `--max_memory` | the machine | upper limit for one task; detected from the machine that runs Nextflow |
| `--adapters` | `NexteraPE-PE.fa` | name of a Trimmomatic adapter file, or a path to your own |

## Settings used in every run

These are the "why this value" decisions. Each one is a parameter, but changing it means your results are no longer comparable with other runs.

| step | setting | why |
|---|---|---|
| Trimmomatic | `-phred33 ILLUMINACLIP:NexteraPE-PE.fa:2:30:10 LEADING:3 TRAILING:3 SLIDINGWINDOW:4:15 MINLEN:36` | Trimmomatic manual defaults. NexteraPE contains the TruSeq and Nextera adapters. Pairs whose partner is dropped are discarded, because every later step uses pairs. Quality encoding is set to Phred+33 (all Illumina data since 2011) instead of auto-detected, which fails on uniform qualities. |
| host removal | minimap2 `-ax sr`; keep pairs with **both** reads unmapped (`-f 12 -F 256`) | A pair with one host read is removed completely, so no host fragment leaks through on a mate. minimap2 is faster than bowtie2 on a 3 Gb genome and has similar sensitivity for short reads. |
| MetaPhlAn | 4.1.1, `mpa_vJun23_CHOCOPhlAnSGB_202403` | This is the database the HUMAnN 3.9 ChocoPhlAn files are built from. Mixing database versions breaks HUMAnN's taxonomic step. |
| HUMAnN | 3.9, reuses the MetaPhlAn profile; outputs in CPM and relative abundance | MetaPhlAn is not run twice. CPM does not depend on sequencing depth, so it suits statistics. |
| assembly | metaSPAdes per sample, `--phred-offset 33` | Highest contiguity for single-sample metagenomes. One assembly per sample keeps strain variation apart; co-assembly merges strains into fragmented consensus. |
| contigs | ≥ 2,000 bp for binning | Below ~2 kb the tetranucleotide frequency is too noisy for binning (MetaBAT2's own recommended minimum is 1,500 bp). |
| coverage | every sample's reads mapped to every assembly (bowtie2 `--sensitive`) | Coverage that co-varies across samples is the strongest binning signal. It gave clearly more and cleaner MAGs than single-sample coverage in our data. |
| MetaBAT2 / CONCOCT | `--seed 42` / `-s 42`; CONCOCT on 10 kb pieces | Without a seed the bins differ between runs. Cutting long contigs into pieces keeps them from dominating CONCOCT's clustering. |
| MaxBin2 | all samples' depths (`-abund_list`) | Same coverage signal as the other binners. "Too few marker genes" counts as 0 bins and is not an error. |
| DAS Tool | DIAMOND, `--score_threshold 0.5` | Default threshold. Combining 3 binners gives more and better MAGs than any single binner. |
| CheckM2 | 1.1.0 with scikit-learn 1.6.1 | Works for reduced-genome lineages (e.g. CPR), unlike CheckM1. The pinned scikit-learn matches the version its models were saved with. |
| MAG tiers | HQ: completeness > 90 % and contamination < 5 %; MQ: ≥ 50 % and < 10 % | MIMAG standard (Bowers et al. 2017). Low-quality bins are not used further. MIMAG HQ also asks for rRNA and tRNA genes, which are not checked here. |
| dRep | `-sa 0.95`, CheckM2 values as `--genomeInfo` | 95 % ANI is the accepted species boundary. CheckM1 is not run a second time. |
| CoverM | identity ≥ 95 %, aligned ≥ 75 % of the read | Counts only reads that belong to the same species as the representative MAG. |
| tree | GTDB-Tk bac120 alignment, IQ-TREE ModelFinder + 1000 ultrafast bootstraps | Uses standard marker genes, and the best model is chosen from the data. Genomes with < 10 % of the alignment filled are left out. |
| AMRFinderPlus | `--plus`, nucleotide + protein + GFF, `--organism` from the GTDB species | Using the gene positions lets it detect partial genes at contig edges. `--organism` adds the curated point mutations for supported species. |
| contig ARGs | Prodigal `-p meta` on **all** contigs, DIAMOND vs CARD protein homolog models, identity ≥ 70 %, e ≤ 1e-5; "whole gene" = ≥ 80 % of the CARD protein covered | Most ARGs are on short or unbinned contigs (plasmids, phages), so a search of MAGs alone misses them. CARD variant models need a specific mutation and are left out, because a homology search cannot judge mutations. |
| geNomad | end-to-end on all contigs | Labels the contigs that carry ARGs as plasmid or virus. |
| dbCAN | consensus of ≥ 2 of 3 methods | Recommended by dbCAN to limit false positives. |

## Outputs

```
results/
  reads/        prepare/ (read counts, MD5), trimmomatic/, host_removal/
  qc/fastqc/    raw/, trimmed/, clean/
  read_based/   metaphlan/ (profiles, merged tables), humann/ (per sample, merged/, split/)
  assembly/     metaspades/, metaquast/, contigs_ge2000/
  binning/      mapping/, depth/, metabat2/, maxbin2/, concoct/, dastool/
  mags/         HQ/, MQ/, mag_quality.tsv, checkm2/, gtdbtk/, drep/, coverm/, tree/, genes/, amrfinderplus/, dbcan/
  contig_args/  diamond/ (CARD hits per sample)
  mobile_elements/genomad/
  summary/      mag_catalog.tsv, species_clusters.tsv, species_abundance.tsv, amr_mag_hits.tsv, card_hits.tsv, sample_summary.tsv, ...
  multiqc/      multiqc_report.html (QC, MAGs per sample, ARG locations, Software versions)
  pipeline_info/ software_versions.yml, report.html, timeline.html, trace.tsv, dag.html
```

The main result is `summary/mag_catalog.tsv`. It has one row per MAG with quality, GTDB taxonomy, species cluster, AMR genes and plasmid/viral contigs.
Details: [docs/output.md](docs/output.md).

## Scope and limitations

- **Short paired-end Illumina reads only.** Long reads (Nanopore/PacBio), single-end reads and hybrid assembly are not supported.
- **Bacteria (and archaea) are the target.** Eukaryotic MAGs are not checked: CheckM2 is not trained for them and GTDB-Tk does not classify them. Viruses are only labelled on contigs by geNomad; they are not binned.
- **Read-based profiles depend on the database.** A species absent from MetaPhlAn's database is invisible to MetaPhlAn and HUMAnN. The MAGs complement this.
- **MAG counts depend on depth and on the number of samples.** Multi-sample coverage helps less with few samples. Low-abundance species (below ~5–10x coverage) seldom form MAGs.
- **MIMAG HQ here does not check rRNA/tRNA genes.** "HQ" means CheckM2 completeness and contamination only.
- **Point mutations come only from AMRFinderPlus, and only for its supported species.** The contig-level CARD search finds acquired genes, not mutations. A hit is "whole" only if it covers ≥ 80 % of the CARD protein.
- **No statistics between groups.** The pipeline produces abundance and gene tables. Group comparisons depend on the study design and are done afterwards.
- metaSPAdes memory grows with sample complexity. Very deep samples (> ~50 M pairs) may need `--max_memory` above 200 GB.

## Running on TRUBA

Full guide: [docs/truba.md](docs/truba.md). It covers the one-time setup, how to keep a run alive after logout, and what to do when something fails. The short version:

```bash
# one-time setup (Java 8 on the login nodes is too old; Nextflow needs 17+)
module load lib/java/jdk-17
mkdir -p /arf/scratch/$USER/bin && cd /arf/scratch/$USER/bin && curl -s https://get.nextflow.io | bash
export PATH=/arf/scratch/$USER/bin:$PATH NXF_VER=26.10.7     # also add these to ~/.bashrc

# each run: inside screen, so the run survives logout (Ctrl-A, D to detach; screen -r autoshotgun to return)
screen -S autoshotgun
cd /arf/scratch/$USER/autoshotgun && git pull
nextflow run main.nf -profile truba,singularity --truba_queue hamsi --input samplesheet.csv ... -resume
```

- **Keep Nextflow running.** SLURM jobs continue after logout, but Nextflow itself runs on the login node and submits each next step. If it stops, the pipeline stops. `screen` keeps it running.
- **`-resume`** continues any stopped run from the last finished step.
- **Queue:** `debug` starts at once but stops jobs after 4 h. To run past 4 h on `debug`, submit Nextflow as a chain of `debug` jobs:
  `sbatch truba/run_on_debug.sh -profile truba,singularity --truba_queue debug --input samplesheet.csv ...`.
  Each round resubmits the next one and continues with `-resume`, and metaSPAdes continues from its checkpoint. No `screen` is needed.
  `hamsi` (3 days per job) waits longer in the queue; use it when a single step needs more than 4 h.

`conf/truba.config` follows these TRUBA rules:
- **Cores:** every multi-core job asks for 56 cores (hamsi requires it).
- **Queue:** at most 4 jobs at once, which is the 224-core user limit.
- **Memory:** given per CPU (`--mem-per-cpu`, 2011 MB, under the 2170 MB limit), because TRUBA limits memory per CPU.
- **Job names:** only letters, digits and `_ . -`, because TRUBA's `sbatch` refuses parentheses, spaces and Turkish letters.
- **Caches:** container and conda caches go in `/arf/scratch/$USER`, because the home quota is small.

Tested on TRUBA in December 2026: the full `-profile test,truba,singularity` run finished in 16 minutes.

## Testing

| | what | how |
|---|---|---|
| lint | Nextflow strict syntax | `nextflow lint .` |
| stub | every step and channel, no tools or databases (seconds) | `nextflow run main.nf -profile test_stub -stub` |
| test | real tools on a small mock community: 3 genomes + host, 3 samples, one of them in two runs | `nextflow run main.nf -profile test,docker` |

Nextflow 25.04 or newer is needed; lint and the stub run are tested with Nextflow 25.10.4 and 26.10.7, the real test with 25.10.4. All three run in GitHub Actions on every push ([.github/workflows/ci.yml](.github/workflows/ci.yml)). The test data is made by `tests/make_test_data.py`.

## Citations

If you use autoshotgun, please cite it ([CITATION.cff](CITATION.cff)) and the tools it runs:
FastQC (Andrews, 2010); SeqKit (Shen et al., 2024); Trimmomatic (Bolger et al., 2014); minimap2 (Li, 2018); SAMtools (Danecek et al., 2021); MetaPhlAn 4 (Blanco-Míguez et al., 2023); HUMAnN 3 (Beghini et al., 2021); metaSPAdes (Nurk et al., 2017); MetaQUAST (Mikheenko et al., 2016); Bowtie 2 (Langmead & Salzberg, 2012); MetaBAT 2 (Kang et al., 2019); MaxBin 2 (Wu et al., 2016); CONCOCT (Alneberg et al., 2014); DAS Tool (Sieber et al., 2018); CheckM2 (Chklovski et al., 2023); GTDB-Tk (Chaumeil et al., 2022) with the GTDB (Parks et al., 2022); dRep (Olm et al., 2017); CoverM (Aroney et al., 2025); IQ-TREE 3 (Wong et al., 2026) with ModelFinder (Kalyaanamoorthy et al., 2017) and UFBoot2 (Hoang et al., 2018); Prodigal (Hyatt et al., 2010); AMRFinderPlus (Feldgarden et al., 2021); CARD (Alcock et al., 2023); DIAMOND (Buchfink et al., 2021); geNomad (Camargo et al., 2024); dbCAN3 (Zheng et al., 2023); MultiQC (Ewels et al., 2016); Nextflow (Di Tommaso et al., 2017); MIMAG (Bowers et al., 2017).

### References
Alcock, B. P., Huynh, W., Chalil, R., Smith, K. W., Raphenya, A. R., Wlodarski, M. A., Edalatmand, A., Petkau, A., Syed, S. A., Tsang, K. K., Baker, S. J. C., Dave, M., McCarthy, M. C., Mukiri, K. M., Nasir, J. A., Golbon, B., Imtiaz, H., Jiang, X., Kaur, K., . . . McArthur, A. G. (2023). CARD 2023: Expanded curation, support for machine learning, and resistome prediction at the Comprehensive Antibiotic Resistance Database. *Nucleic Acids Research*, *51*(D1), D690–D699. https://doi.org/10.1093/nar/gkac920

Alneberg, J., Bjarnason, B. S., de Bruijn, I., Schirmer, M., Quick, J., Ijaz, U. Z., Lahti, L., Loman, N. J., Andersson, A. F., & Quince, C. (2014). Binning metagenomic contigs by coverage and composition. *Nature Methods*, *11*(11), 1144–1146. https://doi.org/10.1038/nmeth.3103

Andrews, S. (2010). *FastQC: A quality control tool for high throughput sequence data* [Computer software]. Babraham Bioinformatics. https://www.bioinformatics.babraham.ac.uk/projects/fastqc/

Aroney, S. T. N., Newell, R. J. P., Nissen, J. N., Camargo, A. P., Tyson, G. W., & Woodcroft, B. J. (2025). CoverM: Read alignment statistics for metagenomics. *Bioinformatics*, *41*(4), btaf147. https://doi.org/10.1093/bioinformatics/btaf147

Beghini, F., McIver, L. J., Blanco-Míguez, A., Dubois, L., Asnicar, F., Maharjan, S., Mailyan, A., Manghi, P., Scholz, M., Thomas, A. M., Valles-Colomer, M., Weingart, G., Zhang, Y., Zolfo, M., Huttenhower, C., Franzosa, E. A., & Segata, N. (2021). Integrating taxonomic, functional, and strain-level profiling of diverse microbial communities with bioBakery 3. *eLife*, *10*, e65088. https://doi.org/10.7554/eLife.65088

Blanco-Míguez, A., Beghini, F., Cumbo, F., McIver, L. J., Thompson, K. N., Zolfo, M., Manghi, P., Dubois, L., Huang, K. D., Thomas, A. M., Nickols, W. A., Piccinno, G., Piperni, E., Punčochář, M., Valles-Colomer, M., Tett, A., Giordano, F., Davies, R., Wolf, J., . . . Segata, N. (2023). Extending and improving metagenomic taxonomic profiling with uncharacterized species using MetaPhlAn 4. *Nature Biotechnology*, *41*(11), 1633–1644. https://doi.org/10.1038/s41587-023-01688-w

Bolger, A. M., Lohse, M., & Usadel, B. (2014). Trimmomatic: A flexible trimmer for Illumina sequence data. *Bioinformatics*, *30*(15), 2114–2120. https://doi.org/10.1093/bioinformatics/btu170

Bowers, R. M., Kyrpides, N. C., Stepanauskas, R., Harmon-Smith, M., Doud, D., Reddy, T. B. K., Schulz, F., Jarett, J., Rivers, A. R., Eloe-Fadrosh, E. A., Tringe, S. G., Ivanova, N. N., Copeland, A., Clum, A., Becraft, E. D., Malmstrom, R. R., Birren, B., Podar, M., Bork, P., . . . Woyke, T. (2017). Minimum information about a single amplified genome (MISAG) and a metagenome-assembled genome (MIMAG) of bacteria and archaea. *Nature Biotechnology*, *35*(8), 725–731. https://doi.org/10.1038/nbt.3893

Buchfink, B., Reuter, K., & Drost, H.-G. (2021). Sensitive protein alignments at tree-of-life scale using DIAMOND. *Nature Methods*, *18*(4), 366–368. https://doi.org/10.1038/s41592-021-01101-x

Camargo, A. P., Roux, S., Schulz, F., Babinski, M., Xu, Y., Hu, B., Chain, P. S. G., Nayfach, S., & Kyrpides, N. C. (2024). Identification of mobile genetic elements with geNomad. *Nature Biotechnology*, *42*(8), 1303–1312. https://doi.org/10.1038/s41587-023-01953-y

Chaumeil, P.-A., Mussig, A. J., Hugenholtz, P., & Parks, D. H. (2022). GTDB-Tk v2: Memory friendly classification with the genome taxonomy database. *Bioinformatics*, *38*(23), 5315–5316. https://doi.org/10.1093/bioinformatics/btac672

Chklovski, A., Parks, D. H., Woodcroft, B. J., & Tyson, G. W. (2023). CheckM2: A rapid, scalable and accurate tool for assessing microbial genome quality using machine learning. *Nature Methods*, *20*(8), 1203–1212. https://doi.org/10.1038/s41592-023-01940-w

Danecek, P., Bonfield, J. K., Liddle, J., Marshall, J., Ohan, V., Pollard, M. O., Whitwham, A., Keane, T., McCarthy, S. A., Davies, R. M., & Li, H. (2021). Twelve years of SAMtools and BCFtools. *GigaScience*, *10*(2), giab008. https://doi.org/10.1093/gigascience/giab008

Di Tommaso, P., Chatzou, M., Floden, E. W., Barja, P. P., Palumbo, E., & Notredame, C. (2017). Nextflow enables reproducible computational workflows. *Nature Biotechnology*, *35*(4), 316–319. https://doi.org/10.1038/nbt.3820

Ewels, P., Magnusson, M., Lundin, S., & Käller, M. (2016). MultiQC: Summarize analysis results for multiple tools and samples in a single report. *Bioinformatics*, *32*(19), 3047–3048. https://doi.org/10.1093/bioinformatics/btw354

Feldgarden, M., Brover, V., Gonzalez-Escalona, N., Frye, J. G., Haendiges, J., Haft, D. H., Hoffmann, M., Pettengill, J. B., Prasad, A. B., Tillman, G. E., Tyson, G. H., & Klimke, W. (2021). AMRFinderPlus and the Reference Gene Catalog facilitate examination of the genomic links among antimicrobial resistance, stress response, and virulence. *Scientific Reports*, *11*, 12728. https://doi.org/10.1038/s41598-021-91456-0

Hoang, D. T., Chernomor, O., von Haeseler, A., Minh, B. Q., & Vinh, L. S. (2018). UFBoot2: Improving the ultrafast bootstrap approximation. *Molecular Biology and Evolution*, *35*(2), 518–522. https://doi.org/10.1093/molbev/msx281

Hyatt, D., Chen, G.-L., LoCascio, P. F., Land, M. L., Larimer, F. W., & Hauser, L. J. (2010). Prodigal: Prokaryotic gene recognition and translation initiation site identification. *BMC Bioinformatics*, *11*, 119. https://doi.org/10.1186/1471-2105-11-119

Kalyaanamoorthy, S., Minh, B. Q., Wong, T. K. F., von Haeseler, A., & Jermiin, L. S. (2017). ModelFinder: Fast model selection for accurate phylogenetic estimates. *Nature Methods*, *14*(6), 587–589. https://doi.org/10.1038/nmeth.4285

Kang, D. D., Li, F., Kirton, E., Thomas, A., Egan, R., An, H., & Wang, Z. (2019). MetaBAT 2: An adaptive binning algorithm for robust and efficient genome reconstruction from metagenome assemblies. *PeerJ*, *7*, e7359. https://doi.org/10.7717/peerj.7359

Langmead, B., & Salzberg, S. L. (2012). Fast gapped-read alignment with Bowtie 2. *Nature Methods*, *9*(4), 357–359. https://doi.org/10.1038/nmeth.1923

Li, H. (2018). Minimap2: Pairwise alignment for nucleotide sequences. *Bioinformatics*, *34*(18), 3094–3100. https://doi.org/10.1093/bioinformatics/bty191

Mikheenko, A., Saveliev, V., & Gurevich, A. (2016). MetaQUAST: Evaluation of metagenome assemblies. *Bioinformatics*, *32*(7), 1088–1090. https://doi.org/10.1093/bioinformatics/btv697

Nurk, S., Meleshko, D., Korobeynikov, A., & Pevzner, P. A. (2017). metaSPAdes: A new versatile metagenomic assembler. *Genome Research*, *27*(5), 824–834. https://doi.org/10.1101/gr.213959.116

Olm, M. R., Brown, C. T., Brooks, B., & Banfield, J. F. (2017). dRep: A tool for fast and accurate genomic comparisons that enables improved genome recovery from metagenomes through de-replication. *The ISME Journal*, *11*(12), 2864–2868. https://doi.org/10.1038/ismej.2017.126

Parks, D. H., Chuvochina, M., Rinke, C., Mussig, A. J., Chaumeil, P.-A., & Hugenholtz, P. (2022). GTDB: An ongoing census of bacterial and archaeal diversity through a phylogenetically consistent, rank normalized and complete genome-based taxonomy. *Nucleic Acids Research*, *50*(D1), D785–D794. https://doi.org/10.1093/nar/gkab776

Shen, W., Sipos, B., & Zhao, L. (2024). SeqKit2: A Swiss army knife for sequence and alignment processing. *iMeta*, *3*(3), e191. https://doi.org/10.1002/imt2.191

Sieber, C. M. K., Probst, A. J., Sharrar, A., Thomas, B. C., Hess, M., Tringe, S. G., & Banfield, J. F. (2018). Recovery of genomes from metagenomes via a dereplication, aggregation and scoring strategy. *Nature Microbiology*, *3*(7), 836–843. https://doi.org/10.1038/s41564-018-0171-1

Wong, T. K. F., Ly-Trong, N., Ren, H., Demotte, P., Baños, H., Roger, A. J., Susko, E., Bielow, C., De Maio, N., Goldman, N., Hahn, M. W., dos Reis, M., Vinh, L. S., Huttley, G., Lanfear, R., & Minh, B. Q. (2026). IQ-TREE 3: Phylogenomic inference software using complex evolutionary models. *Molecular Biology and Evolution*, *43*(5), msag117. https://doi.org/10.1093/molbev/msag117

Wu, Y.-W., Simmons, B. A., & Singer, S. W. (2016). MaxBin 2.0: An automated binning algorithm to recover genomes from multiple metagenomic datasets. *Bioinformatics*, *32*(4), 605–607. https://doi.org/10.1093/bioinformatics/btv638

Zheng, J., Ge, Q., Yan, Y., Zhang, X., Huang, L., & Yin, Y. (2023). dbCAN3: Automated carbohydrate-active enzyme and substrate annotation. *Nucleic Acids Research*, *51*(W1), W115–W121. https://doi.org/10.1093/nar/gkad328

## License

[MIT](LICENSE)
