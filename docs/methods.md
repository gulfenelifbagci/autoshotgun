# Methods

- [Settings used in every run](#settings-used-in-every-run)
- [A methods paragraph for your paper](#a-methods-paragraph-for-your-paper)
- [Scope and limitations](#scope-and-limitations)

## Settings used in every run

These are the "why this value" decisions. Each one is a parameter, but changing it means your results are no longer comparable with other runs.

| step | setting | why |
|---|---|---|
| fastp (default, `--trimmer fastp`) | `--detect_adapter_for_pe --qualified_quality_phred 15 --length_required 36 --cut_right --cut_right_window_size 4 --cut_right_mean_quality 15` | The quality and length settings are the same decisions as the Trimmomatic ones below, so results stay comparable. fastp finds the adapter from the overlap of the two reads instead of being given a file, which removes a real failure mode (see the Trimmomatic row), and it trims the poly-G tails that two-colour chemistry (NovaSeq, NextSeq) writes at the end of short reads — Trimmomatic cannot do either. Pairs whose partner is dropped are discarded, because every later step uses pairs. |
| Trimmomatic (`--trimmer trimmomatic`) | `-phred33 ILLUMINACLIP:NexteraPE-PE.fa:2:30:10 LEADING:3 TRAILING:3 SLIDINGWINDOW:4:15 MINLEN:36` | Trimmomatic manual defaults, kept so that a study run before fastp was added can be repeated exactly. **Note on the adapter file:** `NexteraPE-PE.fa` holds the Nextera transposase sequences only — it does **not** contain the TruSeq read-through adapter. A TruSeq-prepared library trimmed with it keeps its adapters, which shows up later as chimeric contig ends and spurious short ORFs, with no error anywhere. If you use this trimmer, pass the adapter file that matches your library preparation with `--adapters`. This is the reason fastp is now the default. Quality encoding is set to Phred+33 (all Illumina data since 2011) instead of auto-detected, which fails on uniform qualities. |
| contaminant removal | minimap2 `-ax sr` against one index of the host genome + PhiX174 (+ `--contaminant_fasta`); keep pairs with **both** reads unmapped | A pair with one contaminant read is removed completely, so no host fragment leaks through on a mate. minimap2 is faster than bowtie2 on a 3 Gb genome and has similar sensitivity for short reads. One index means one pass instead of one per contaminant; the primary alignments are counted per reference in the same pass, so `sample_summary.tsv` still reports PhiX and host apart. |
| PhiX174 | removed by default (`--skip_phix` to keep it) | PhiX is a control library the sequencing centre adds; it is not part of the sample. Left in, it assembles into a contig and is then called a virus. Only this spike-in is removed. Phages that belong to the community are kept on purpose: they carry resistance genes, prophages sit inside bacterial genomes, and `card_hits.tsv` reports which ARGs sit on a viral contig. geNomad labels those contigs rather than deleting them. |
| MetaPhlAn | 4.1.1, `mpa_vJun23_CHOCOPhlAnSGB_202403` | This is the database the HUMAnN 3.9 ChocoPhlAn files are built from. Mixing database versions breaks HUMAnN's taxonomic step. |
| HUMAnN | 3.9, reuses the MetaPhlAn profile; outputs in CPM and relative abundance | MetaPhlAn is not run twice. CPM does not depend on sequencing depth, so it suits statistics. |
| assembly | metaSPAdes per sample, `--phred-offset 33` (`--assembler megahit` for MEGAHIT) | Highest contiguity for single-sample metagenomes. One assembly per sample keeps strain variation apart; co-assembly merges strains into fragmented consensus. MEGAHIT is offered for runs where speed and memory matter more than contig length; it changes the assembly, so do not mix the two within one study. |
| contigs | ≥ 2,000 bp for binning | Below ~2 kb the tetranucleotide frequency is too noisy for binning. For reference: MetaBAT2's own default is 2,500 bp and 1,500 bp is the shortest contig it accepts, while published binning benchmarks commonly use 1,000–1,500 bp. 2,000 bp is a middle value and has not been compared against 1,500 bp on our own data. |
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
| contig ARGs | Prodigal `-p meta` on **all** contigs, DIAMOND vs CARD protein homolog models, identity ≥ 70 %, query coverage ≥ 70 %, e ≤ 1e-5; "whole gene" = ≥ 80 % of the CARD protein covered | Most ARGs are on short or unbinned contigs (plasmids, phages), so a search of MAGs alone misses them. CARD variant models need a specific mutation and are left out, because a homology search cannot judge mutations. The coverage threshold stops a fragment match (a 38 aa alignment to a 500 aa protein) being reported as a resistance gene. |
| best CARD hit | DIAMOND runs at its default of 25 targets per protein; one hit is then chosen by: **1.** highest bit score, **2.** lowest e-value, **3.** first accession alphabetically | `--max-target-seqs 1` does not return the best hit: DIAMOND applies the limit during the search, ranking candidates by their ungapped extension score, so the best alignment can be discarded before it is computed, and the manual gives no guarantee of consistency. Rule 1 is the standard meaning of "best hit" and, for one query against one database, ranks identically to the e-value. Rule 2 separates hits whose bit scores only look equal because they are printed to one decimal. Rule 3 breaks a real tie: arbitrary, but written down and the same in every run. `--block-size` and `--algo` are fixed for the same reason, because DIAMOND documents that results differ between their settings. |
| geNomad | end-to-end on all contigs | Labels the contigs that carry ARGs as plasmid or virus. |
| dbCAN | consensus of ≥ 2 of 3 methods | Recommended by dbCAN to limit false positives. |

## A methods paragraph for your paper

Copy the paragraph below into your methods, check it against your run, and fill in the parts in brackets.
Tool versions are those pinned in this release; your run's exact versions and database releases are in `pipeline_info/software_versions.yml`.

> Shotgun metagenomic reads were processed with autoshotgun v[VERSION] (Nextflow [NEXTFLOW VERSION]).
> Runs of the same sample were joined, and read pairs were checked for matching counts [and against their MD5 sums].
> Adapters and low-quality bases were removed with Trimmomatic 0.39 (ILLUMINACLIP NexteraPE-PE:2:30:10, LEADING:3, TRAILING:3, SLIDINGWINDOW:4:15, MINLEN:36), keeping only intact pairs.
> Host reads were removed by mapping to [HOST GENOME] with minimap2 2.30 (`-ax sr`); pairs in which either read mapped were discarded.
> Taxonomic profiles were obtained with MetaPhlAn 4.1.1 (database mpa_vJun23_CHOCOPhlAnSGB_202403) and functional profiles with HUMAnN 3.9, normalised to copies per million.
> Each sample was assembled with metaSPAdes (SPAdes 4.3.0), and contigs of at least 2,000 bp were binned with MetaBAT2 2.17, MaxBin2 2.2.7 and CONCOCT 1.1.0, using the coverage of every sample's reads on every assembly (Bowtie2 2.5.5, `--sensitive`).
> Bins were combined with DAS Tool 1.1.7 (score threshold 0.5), and their completeness and contamination were estimated with CheckM2 1.1.0.
> Bins with > 90 % completeness and < 5 % contamination were classed as high-quality and bins with ≥ 50 % completeness and < 10 % contamination as medium-quality MAGs, following the completeness and contamination criteria of MIMAG (rRNA and tRNA genes were not assessed).
> MAGs were classified with GTDB-Tk 2.8.0 (GTDB release [RELEASE]) and dereplicated into species-level clusters at 95 % ANI with dRep 4.0.3.
> The abundance of each species representative was estimated with CoverM 0.8.0 (reads with ≥ 95 % identity over ≥ 75 % of their length).
> A maximum-likelihood tree of the representatives was inferred from the GTDB-Tk bac120 marker alignment with IQ-TREE 3.1.4, using ModelFinder and 1,000 ultrafast bootstrap replicates.
> Antimicrobial resistance genes and point mutations in MAGs were identified with AMRFinderPlus 4.2.7 (database [VERSION], `--plus`, organism-specific mutations where the GTDB species is supported).
> In addition, genes on all contigs were predicted with Prodigal 2.6.3 and searched against the CARD [VERSION] protein homolog models with DIAMOND 2.2.1 (≥ 70 % identity, e-value ≤ 1e-5), and plasmid and viral contigs were identified with geNomad 1.13.0 (database [VERSION]).
> [CAZymes were annotated with dbCAN 5.2.9, keeping genes called by at least two of its three methods.]

Remove the sentences for steps you did not run (they are listed as skipped at the start of the run), and cite the tools: [CITATIONS.md](../CITATIONS.md).

## Scope and limitations

- **Short paired-end Illumina reads only.** Long reads (Nanopore/PacBio), single-end reads and hybrid assembly are not supported.
- **Bacteria (and archaea) are the target.** Eukaryotic MAGs are not checked: CheckM2 is not trained for them and GTDB-Tk does not classify them. Viruses are only labelled on contigs by geNomad; they are not binned.
- **Read-based profiles depend on the database.** A species absent from MetaPhlAn's database is invisible to MetaPhlAn and HUMAnN. The MAGs complement this.
- **MAG counts depend on depth and on the number of samples.** Multi-sample coverage helps less with few samples. Low-abundance species (below ~5–10x coverage) seldom form MAGs.
- **MIMAG HQ here does not check rRNA/tRNA genes.** "HQ" means CheckM2 completeness and contamination only.
- **Point mutations come only from AMRFinderPlus, and only for its supported species.** The contig-level CARD search finds acquired genes, not mutations. A hit is "whole" only if it covers ≥ 80 % of the CARD protein.
- **No statistics between groups.** The pipeline produces abundance and gene tables. Group comparisons depend on the study design and are done afterwards.
- metaSPAdes memory grows with sample complexity. Very deep samples (> ~50 M pairs) may need `--max_memory` above 200 GB.
