#!/usr/bin/env nextflow
/*
 * autoshotgun: one fixed shotgun metagenomics workflow, raw paired-end FASTQ to MAGs, abundance and resistance genes
 *
 *   Reads      join runs (MD5 + R1/R2 count check) -> FastQC -> Trimmomatic -> FastQC -> host removal (minimap2) -> FastQC
 *   Read-based MetaPhlAn 4 (species profile) -> HUMAnN 3 (gene families, pathways, KEGG Orthology)
 *   Assembly   metaSPADES per sample -> metaQUAST -> contigs >= 2 kb
 *   Binning    every sample's reads mapped to every assembly (bowtie2) -> MetaBAT2 + MaxBin2 + CONCOCT -> DAS Tool
 *   MAGs       CheckM2 -> MIMAG tiers -> GTDB-Tk -> dRep (95 % ANI species) -> CoverM -> marker-gene tree (IQ-TREE)
 *              -> AMRFinderPlus (+ point mutations by species) -> dbCAN (optional)
 *   Contigs    all contigs: CARD homolog search (where are the ARGs: in MAGs, unbinned, short contigs) + geNomad
 *   Report     summary tables, software versions, MultiQC
 *
 * A step whose database is not given is skipped (listed at the start of the run).
 */
nextflow.enable.dsl = 2

include { PREPARE_READS                } from './modules/local/prepare_reads'
include { FASTQC as FASTQC_RAW         } from './modules/local/fastqc'
include { FASTQC as FASTQC_TRIMMED     } from './modules/local/fastqc'
include { FASTQC as FASTQC_CLEAN       } from './modules/local/fastqc'
include { TRIMMOMATIC                  } from './modules/local/trimmomatic'
include { MINIMAP2_INDEX               } from './modules/local/minimap2_index'
include { HOST_REMOVAL                 } from './modules/local/host_removal'
include { METAPHLAN                    } from './modules/local/metaphlan'
include { METAPHLAN_MERGE              } from './modules/local/metaphlan_merge'
include { HUMANN                       } from './modules/local/humann'
include { HUMANN_JOIN                  } from './modules/local/humann_join'
include { METASPADES                   } from './modules/local/metaspades'
include { METAQUAST                    } from './modules/local/metaquast'
include { FILTER_CONTIGS               } from './modules/local/filter_contigs'
include { BOWTIE2_BUILD                } from './modules/local/bowtie2_build'
include { BOWTIE2_MAP                  } from './modules/local/bowtie2_map'
include { JGI_DEPTH                    } from './modules/local/jgi_depth'
include { METABAT2                     } from './modules/local/metabat2'
include { MAXBIN2                      } from './modules/local/maxbin2'
include { CONCOCT                      } from './modules/local/concoct'
include { DASTOOL                      } from './modules/local/dastool'
include { CHECKM2                      } from './modules/local/checkm2'
include { MAG_FILTER                   } from './modules/local/mag_filter'
include { GTDBTK_CLASSIFY              } from './modules/local/gtdbtk_classify'
include { DREP                         } from './modules/local/drep'
include { COVERM                       } from './modules/local/coverm'
include { GTDBTK_ALIGN                 } from './modules/local/gtdbtk_align'
include { IQTREE                       } from './modules/local/iqtree'
include { PRODIGAL_MAGS                } from './modules/local/prodigal_mags'
include { AMRFINDER                    } from './modules/local/amrfinder'
include { DBCAN                        } from './modules/local/dbcan'
include { PRODIGAL_CONTIGS             } from './modules/local/prodigal_contigs'
include { CARD_PREPARE                 } from './modules/local/card_prepare'
include { CARD_SEARCH                  } from './modules/local/card_search'
include { GENOMAD                      } from './modules/local/genomad'
include { SUMMARY                      } from './modules/local/summary'
include { SOFTWARE_VERSIONS            } from './modules/local/software_versions'
include { MULTIQC                      } from './modules/local/multiqc'

def helpMessage() {
    log.info """
    autoshotgun ${workflow.manifest.version}

    nextflow run main.nf -profile singularity \\
        --input samplesheet.csv --outdir results \\
        --host_fasta GRCh38.fa.gz --metaphlan_db db/metaphlan --checkm2_db db/checkm2/uniref100.KO.1.dmnd ...

    Required
      --input            Samplesheet (CSV/TSV: sample,fastq_1,fastq_2[,run,md5_1,md5_2,other columns]).
                         Rows with the same sample are runs of that sample and are joined.
                         A folder of FASTQ files instead: writes a samplesheet to check and stops.

    Databases (a step whose database is not given is skipped; see docs/databases.md)
      --host_fasta            Host genome FASTA (or a minimap2 .mmi index)   -> host removal
      --metaphlan_db          MetaPhlAn bowtie2 database folder              -> species profile
      --humann_nucleotide_db  ChocoPhlAn folder     } both                   -> HUMAnN
      --humann_protein_db     UniRef90 folder       }
      --humann_utility_db     utility_mapping folder                         -> KEGG Orthology tables
      --checkm2_db            CheckM2 DIAMOND database (.dmnd)               -> MAG quality, and all MAG steps below
      --gtdbtk_db             GTDB-Tk reference data folder                  -> taxonomy, tree
      --amrfinder_db          AMRFinderPlus database folder                  -> resistance genes in MAGs
      --card_db               CARD data folder                               -> resistance genes on all contigs
      --genomad_db            geNomad database folder                        -> plasmids, viruses
      --dbcan_db              dbCAN database folder (with --run_dbcan)       -> CAZymes

    Switches
      --skip_host_removal     Reads are not from a host (or host reads were already removed)
      --skip_assembly         Read-based analysis only
      --binning_coverage      multi (every sample's reads on every assembly) or single   [${params.binning_coverage}]
      --outdir                Output folder                                              [${params.outdir}]
      --max_cpus / --max_memory   Upper limits for one task                [all of the machine running Nextflow]

    Every other setting has a fixed, documented default (README: "Settings used in every run").
    """.stripIndent()
}

// ---------------------------------------------------------------------------------------------
// Samplesheet helpers (Nextflow strict syntax: plain functions, no top-level statements)
// ---------------------------------------------------------------------------------------------
def isFastq(name) {
    return name ==~ /(?i).*\.(fastq|fq)(\.gz)?$/
}

// Comma, semicolon (Turkish/European Excel) or tab, whichever the header line uses most
def detectSeparator(f) {
    def first = (f.readLines()[0] ?: '').replace('﻿', '')
    def counts = [',': first.count(','), ';': first.count(';'), '\t': first.count('\t')]
    def best = counts.max { e -> e.value }
    return best.value > 0 ? best.key : ','
}

def resolveFastq(sheet, p) {
    def f = (p.startsWith('/') || p.contains('://')) ? file(p) : file(sheet.parent.resolve(p).toString())
    if (!f.exists()) error "File not found: ${p} (relative paths are read from the samplesheet's folder: ${sheet.parent})"
    if (!isFastq(f.name)) error "Not a FASTQ file (.fastq, .fq, .fastq.gz or .fq.gz): ${p}"
    return f
}

def readSamplesheet(path) {
    def sheet = file(path, checkIfExists: true)
    def sep   = detectSeparator(sheet)
    def rows  = sheet.splitCsv(header: true, strip: true, sep: sep, quote: '"')
        .collect { r -> r.collectEntries { k, v -> [(k.replace('﻿', '').trim()): v?.trim()] } }   // Excel BOM
        .findAll { r -> r.values().any { v -> v } }                                                       // empty lines
    if (!rows) error "Samplesheet ${path} is empty."
    def absent = ['sample', 'fastq_1', 'fastq_2'] - rows[0].keySet()
    if (absent) error "Samplesheet is missing column(s): ${absent.join(', ')}. The first line must start with: sample,fastq_1,fastq_2"

    def bySample = [:]      // LinkedHashMap: keeps samplesheet order
    def seenFiles = [] as Set
    rows.eachWithIndex { row, i ->
        def line = i + 2
        if (!(row.sample ==~ /[A-Za-z][A-Za-z0-9._-]*/))
            error "Line ${line}: sample name '${row.sample}': use English letters, digits, '.', '_' or '-', starting with a letter (no spaces)"
        if (row.sample.contains('__')) error "Line ${line}: sample name '${row.sample}' must not contain '__' (used in MAG names)"
        if (!row.fastq_1 || !row.fastq_2) error "Line ${line} (${row.sample}): fastq_1 and fastq_2 are both required"
        def r1 = resolveFastq(sheet, row.fastq_1)
        def r2 = resolveFastq(sheet, row.fastq_2)
        [r1, r2].each { f -> if (!seenFiles.add(f.toString())) error "Line ${line}: ${f} is listed more than once" }
        if (r1 == r2) error "Line ${line}: fastq_1 and fastq_2 are the same file"
        ['md5_1', 'md5_2'].each { k ->
            if (row[k] && !(row[k] ==~ /(?i)[0-9a-f]{32}/)) error "Line ${line}: ${k} '${row[k]}' is not an MD5 sum (32 hexadecimal characters)"
        }
        def s = bySample.get(row.sample, [runs: [], r1: [], r2: [], md5_1: [], md5_2: []])
        def run = row.run ?: "${row.sample}_${s.runs.size() + 1}".toString()
        if (s.runs.contains(run)) error "Line ${line}: run '${run}' of sample ${row.sample} is listed twice"
        s.runs << run
        s.r1 << r1
        s.r2 << r2
        s.md5_1 << (row.md5_1 ?: '').toLowerCase()
        s.md5_2 << (row.md5_2 ?: '').toLowerCase()
    }
    def samples = bySample.collect { id, s ->
        [[id: id, runs: s.runs, md5_1: s.md5_1, md5_2: s.md5_2], s.r1, s.r2]
    }
    def multi = samples.findAll { x -> x[0].runs.size() > 1 }
    log.info "Samplesheet: ${samples.size()} samples from ${rows.size()} runs" +
        (multi ? "; joined: ${multi.collect { x -> "${x[0].id} (${x[0].runs.size()} runs)" }.join(', ')}" : '')
    if (samples.size() < 2 && !params.skip_assembly && params.binning_coverage == 'multi')
        log.warn "Only one sample: multi-sample coverage gives no benefit; binning uses this sample's own reads."
    return samples
}

// Extra samplesheet columns (e.g. group, sex, age): one value per sample, added to the summary tables next to Sample.
// Read separately from readSamplesheet, so the sample channels (and -resume) do not change when columns are added.
def sampleMetadata(path) {
    def sheet = file(path, checkIfExists: true)
    def rows  = sheet.splitCsv(header: true, strip: true, sep: detectSeparator(sheet), quote: '"')
        .collect { r -> r.collectEntries { k, v -> [(k.replace('﻿', '').trim()): v?.trim()] } }
        .findAll { r -> r.values().any { v -> v } }
    def known = ['sample', 'run', 'fastq_1', 'fastq_2', 'md5_1', 'md5_2']
    def cols  = rows ? rows[0].keySet().findAll { k -> k && !known.contains(k) }.collect { k -> k.toString() } : []
    if (!cols) return null
    def bySample = [:]
    rows.eachWithIndex { row, i ->
        def m = bySample.get(row.sample, [:])
        cols.each { c ->
            def v = (row[c] ?: '').replaceAll(/[\t\r\n]+/, ' ')
            if (v && m[c] && m[c] != v)
                error "Line ${i + 2}: sample ${row.sample} has '${m[c]}' and '${v}' in column '${c}'. Runs of one sample need the same value (or leave it empty in the other runs)."
            if (v || !m.containsKey(c)) m[c] = v
        }
    }
    def lines = [(['Sample'] + cols.collect { c -> c.replaceAll(/[\s'"]+/, '_') }).join('\t')]
    bySample.each { s, m -> lines << ([s] + cols.collect { c -> m[c] ?: 'NA' }).join('\t') }
    log.info "Samplesheet metadata columns (added to the summary tables): ${cols.join(', ')}"
    return lines.join('\n') + '\n'
}

// Sample name from a file-name prefix: Illumina suffix removed, accents and Turkish letters to ASCII
def cleanSampleName(p) {
    def n = p.replaceAll(/_S\d+(_L\d{3})?$/, '')
    n = java.text.Normalizer.normalize(n, java.text.Normalizer.Form.NFD).replaceAll(/\p{M}/, '')
    n = n.replace('ı', 'i').replace('İ', 'I').replaceAll(/[^A-Za-z0-9._-]/, '_').replaceAll(/_{2,}/, '_')
    return (n ==~ /[A-Za-z].*/) ? n : 'S' + n
}

def uniqueName(n, used) {
    def u = used.contains(n) ? (2..100000).collect { k -> "${n}_${k}".toString() }.find { c -> !used.contains(c) } : n
    used.add(u)
    return u
}

// --input <folder>: pair R1/R2 files by name and write a samplesheet to check
def draftSamplesheet(dir) {
    def fq = dir.listFiles().findAll { f -> f.isFile() && isFastq(f.name) }.sort { f -> f.name }
    if (!fq) error "No FASTQ files (.fastq, .fq, .fastq.gz, .fq.gz) in ${dir}"
    if (fq.any { f -> f.name.contains('�') })
        error "Some file names contain characters that cannot be read with the current system language setting. Run with a UTF-8 locale (export LANG=C.UTF-8) or rename the files using English letters only."
    def pairs = [:]
    def unmatched = []
    fq.each { f ->
        def m = f.name =~ /^(.+?)[._-]R?([12])(_001)?\.(?i:fastq|fq)(\.gz)?$/
        if (m.matches()) {
            pairs.get(m.group(1), [:])[m.group(2)] = f
        } else {
            unmatched << f.name
        }
    }
    def complete = pairs.findAll { _k, v -> v['1'] && v['2'] }
    unmatched += pairs.findAll { _k, v -> !(v['1'] && v['2']) }.collect { _k, v -> v.values()*.name }.flatten()
    if (!complete) error "Could not pair any R1/R2 files in ${dir}. Expected names like S1_R1.fastq.gz / S1_R2.fastq.gz or ERR123_1.fastq.gz / ERR123_2.fastq.gz."

    def used = [] as Set
    def lines = ['sample,run,fastq_1,fastq_2']
    complete.each { k, v -> lines << "${uniqueName(cleanSampleName(k), used)},${k},${v['1']},${v['2']}".toString() }
    def target = file("${workflow.launchDir}/samplesheet.csv")
    if (target.exists()) target = file("${workflow.launchDir}/samplesheet_draft.csv")
    target.text = lines.join('\n') + '\n'

    log.info "\n${complete.size()} read pairs found in ${dir}\nSamplesheet written to: ${target}\n\n" +
             "Next step: check the 'sample' column. Several runs of the same person/specimen get the SAME sample name\n" +
             "(they are joined before analysis). Optionally add md5_1 / md5_2 columns. Then run again with --input ${target.name}\n"
    if (unmatched) log.warn "Files without a matching R1/R2 partner (not included): ${unmatched.join(', ')}"
}

def dbOrNull(p) {
    return p ? file(p, checkIfExists: true) : null
}

// Which steps run with the databases given; printed once at the start
def stepPlan() {
    def skipped = []
    if (params.skip_host_removal)          skipped << 'host removal (--skip_host_removal)'
    else if (!params.host_fasta)           skipped << 'host removal (no --host_fasta)'
    if (!params.metaphlan_db)              skipped << 'MetaPhlAn and HUMAnN (no --metaphlan_db)'
    else if (!(params.humann_nucleotide_db && params.humann_protein_db)) skipped << 'HUMAnN (needs --humann_nucleotide_db and --humann_protein_db)'
    if (params.skip_assembly)              skipped << 'assembly, binning and all MAG/contig steps (--skip_assembly)'
    else {
        if (!params.checkm2_db)            skipped << 'CheckM2 and all MAG steps after binning (no --checkm2_db)'
        else {
            if (!params.gtdbtk_db)         skipped << 'GTDB-Tk taxonomy and tree (no --gtdbtk_db)'
            if (!params.amrfinder_db)      skipped << 'AMRFinderPlus (no --amrfinder_db)'
            if (params.run_dbcan && !params.dbcan_db) skipped << 'dbCAN (--run_dbcan without --dbcan_db)'
        }
        if (!params.card_db)               skipped << 'contig-level CARD search (no --card_db)'
        if (!params.genomad_db)            skipped << 'geNomad (no --genomad_db)'
    }
    if (skipped) log.warn "Steps skipped in this run:\n  - ${skipped.join('\n  - ')}"
    if (!(params.binning_coverage in ['multi', 'single'])) error "--binning_coverage must be 'multi' or 'single'"
}

workflow {
    if (params.help) {
        helpMessage()
    } else if (params.input == null) {
        error "Missing required parameter: --input. Use --help."
    } else if (file(params.input).isDirectory()) {
        draftSamplesheet(file(params.input))
    } else {
        def samples = readSamplesheet(params.input)
        stepPlan()
        def no_file = file("${projectDir}/assets/NO_FILE", checkIfExists: true)
        def ch_versions = channel.empty()
        def ch_mqc = channel.empty()
        def ch_summary = channel.empty()
        def metadata = sampleMetadata(params.input)
        if (metadata) ch_summary = ch_summary.mix(channel.of(metadata).collectFile(name: 'sample_metadata.tsv'))

        // ---------------------------------------------------------------- reads
        PREPARE_READS(channel.fromList(samples))
        def ch_raw = PREPARE_READS.out.reads
        FASTQC_RAW(ch_raw, 'raw')

        def adapter_file = params.adapters.contains('/') ? file(params.adapters, checkIfExists: true) : no_file
        TRIMMOMATIC(ch_raw, adapter_file)
        FASTQC_TRIMMED(TRIMMOMATIC.out.reads, 'trimmed')

        def ch_clean = TRIMMOMATIC.out.reads
        if (params.host_fasta && !params.skip_host_removal) {
            def host = file(params.host_fasta, checkIfExists: true)
            def ch_index = channel.value(host)
            if (!host.name.endsWith('.mmi')) {
                MINIMAP2_INDEX(host)
                ch_index = MINIMAP2_INDEX.out.index
                ch_versions = ch_versions.mix(MINIMAP2_INDEX.out.versions)
            }
            HOST_REMOVAL(TRIMMOMATIC.out.reads, ch_index)
            ch_clean = HOST_REMOVAL.out.reads
            FASTQC_CLEAN(ch_clean, 'clean')
            ch_versions = ch_versions.mix(HOST_REMOVAL.out.versions, FASTQC_CLEAN.out.versions)
            ch_mqc = ch_mqc.mix(FASTQC_CLEAN.out.zip.map { _m, z -> z }.flatten())
            ch_summary = ch_summary.mix(HOST_REMOVAL.out.stats)
        }
        ch_versions = ch_versions.mix(PREPARE_READS.out.versions, FASTQC_RAW.out.versions, TRIMMOMATIC.out.versions, FASTQC_TRIMMED.out.versions)
        ch_mqc = ch_mqc.mix(FASTQC_RAW.out.zip.map { _m, z -> z }.flatten(), FASTQC_TRIMMED.out.zip.map { _m, z -> z }.flatten(), TRIMMOMATIC.out.log)
        ch_summary = ch_summary.mix(PREPARE_READS.out.stats)

        // ---------------------------------------------------------------- read-based profiles
        if (params.metaphlan_db) {
            METAPHLAN(ch_clean, dbOrNull(params.metaphlan_db))
            METAPHLAN_MERGE(METAPHLAN.out.profile.map { _m, p -> p }.collect())
            ch_versions = ch_versions.mix(METAPHLAN.out.versions, METAPHLAN_MERGE.out.versions)
            if (params.humann_nucleotide_db && params.humann_protein_db) {
                HUMANN(ch_clean.join(METAPHLAN.out.profile), dbOrNull(params.humann_nucleotide_db), dbOrNull(params.humann_protein_db))
                HUMANN_JOIN(HUMANN.out.tables.map { _m, t -> t }.flatten().collect(),
                            params.humann_utility_db ? dbOrNull(params.humann_utility_db) : no_file)
                ch_versions = ch_versions.mix(HUMANN.out.versions, HUMANN_JOIN.out.versions)
            }
        }

        // ---------------------------------------------------------------- assembly and binning
        if (!params.skip_assembly) {
            // SPAdes working folders that survive a stopped attempt (see modules/local/metaspades.nf)
            def spades_checkpoints = file("${workflow.workDir}/spades_checkpoints")
            spades_checkpoints.mkdirs()
            METASPADES(ch_clean, spades_checkpoints.toString())
            METAQUAST(METASPADES.out.contigs
                .toSortedList { a, b -> a[0].id <=> b[0].id }
                .map { list -> [list.collect { x -> x[0].id }, list.collect { x -> x[1] }] })
            FILTER_CONTIGS(METASPADES.out.contigs)
            def ch_contigs = FILTER_CONTIGS.out.contigs
            ch_versions = ch_versions.mix(METASPADES.out.versions, METAQUAST.out.versions, FILTER_CONTIGS.out.versions)
            ch_mqc = ch_mqc.mix(METAQUAST.out.report)
            ch_summary = ch_summary.mix(FILTER_CONTIGS.out.stats)

            // coverage: every sample's reads on every assembly ('multi'), or each sample's own reads ('single')
            BOWTIE2_BUILD(ch_contigs)
            def multi = params.binning_coverage == 'multi'
            def ch_pairs = multi
                ? BOWTIE2_BUILD.out.index.combine(ch_clean)
                : BOWTIE2_BUILD.out.index.join(ch_clean).map { m, idx, reads -> [m, idx, m, reads] }
            BOWTIE2_MAP(ch_pairs)
            def ch_bams = BOWTIE2_MAP.out.bam.groupTuple(size: multi ? samples.size() : 1)
            JGI_DEPTH(ch_bams)
            ch_versions = ch_versions.mix(BOWTIE2_BUILD.out.versions, BOWTIE2_MAP.out.versions, JGI_DEPTH.out.versions)
            ch_mqc = ch_mqc.mix(BOWTIE2_MAP.out.log)

            def ch_contigs_depth = ch_contigs.join(JGI_DEPTH.out.depth)
            METABAT2(ch_contigs_depth)
            MAXBIN2(ch_contigs_depth)
            CONCOCT(ch_contigs.join(ch_bams))
            DASTOOL(ch_contigs.join(METABAT2.out.contig2bin).join(MAXBIN2.out.contig2bin).join(CONCOCT.out.contig2bin))
            ch_versions = ch_versions.mix(METABAT2.out.versions, MAXBIN2.out.versions, CONCOCT.out.versions, DASTOOL.out.versions)
            ch_summary = ch_summary.mix(DASTOOL.out.summary)

            // ------------------------------------------------------------ MAGs
            if (params.checkm2_db) {
                def ch_bins = DASTOOL.out.bins.map { _m, b -> b }.flatten().collect()
                CHECKM2(ch_bins, dbOrNull(params.checkm2_db))
                MAG_FILTER(ch_bins, CHECKM2.out.report)
                def ch_mags = MAG_FILTER.out.hq.mix(MAG_FILTER.out.mq).flatten().collect()
                ch_versions = ch_versions.mix(CHECKM2.out.versions, MAG_FILTER.out.versions)
                ch_mqc = ch_mqc.mix(MAG_FILTER.out.mqc)
                ch_summary = ch_summary.mix(MAG_FILTER.out.quality, ch_mags.flatten())

                def ch_gtdb = channel.value(no_file)
                if (params.gtdbtk_db) {
                    GTDBTK_CLASSIFY(ch_mags, dbOrNull(params.gtdbtk_db))
                    ch_gtdb = GTDBTK_CLASSIFY.out.summary.collect()
                    ch_versions = ch_versions.mix(GTDBTK_CLASSIFY.out.versions)
                    ch_summary = ch_summary.mix(GTDBTK_CLASSIFY.out.summary.flatten())
                }

                DREP(ch_mags, MAG_FILTER.out.quality)
                def ch_reps = DREP.out.representatives.flatten().collect()
                COVERM(ch_clean.combine(ch_reps.map { r -> [r] }))
                ch_versions = ch_versions.mix(DREP.out.versions, COVERM.out.versions)
                ch_summary = ch_summary.mix(DREP.out.clusters, DREP.out.winners, COVERM.out.tsv)

                if (params.gtdbtk_db) {
                    GTDBTK_ALIGN(ch_reps, dbOrNull(params.gtdbtk_db))
                    IQTREE(GTDBTK_ALIGN.out.msa)
                    ch_versions = ch_versions.mix(GTDBTK_ALIGN.out.versions, IQTREE.out.versions)
                }

                PRODIGAL_MAGS(ch_mags)
                ch_versions = ch_versions.mix(PRODIGAL_MAGS.out.versions)
                if (params.amrfinder_db) {
                    AMRFINDER(ch_mags, PRODIGAL_MAGS.out.faa, PRODIGAL_MAGS.out.gff, ch_gtdb, dbOrNull(params.amrfinder_db))
                    ch_versions = ch_versions.mix(AMRFINDER.out.versions)
                    ch_summary = ch_summary.mix(AMRFINDER.out.tsv.flatten())
                }
                if (params.run_dbcan && params.dbcan_db) {
                    DBCAN(PRODIGAL_MAGS.out.faa, dbOrNull(params.dbcan_db))
                    ch_versions = ch_versions.mix(DBCAN.out.versions)
                    ch_summary = ch_summary.mix(DBCAN.out.overview)
                }
            }

            // ------------------------------------------------------------ all contigs: ARGs and mobile elements
            if (params.card_db) {
                PRODIGAL_CONTIGS(METASPADES.out.contigs)
                CARD_PREPARE(dbOrNull(params.card_db))
                CARD_SEARCH(PRODIGAL_CONTIGS.out.faa, CARD_PREPARE.out.dmnd)
                ch_versions = ch_versions.mix(PRODIGAL_CONTIGS.out.versions, CARD_PREPARE.out.versions, CARD_SEARCH.out.versions)
                ch_summary = ch_summary.mix(CARD_SEARCH.out.hits, CARD_PREPARE.out.aro)
            }
            if (params.genomad_db) {
                GENOMAD(METASPADES.out.contigs, dbOrNull(params.genomad_db))
                ch_versions = ch_versions.mix(GENOMAD.out.versions)
                ch_summary = ch_summary.mix(GENOMAD.out.plasmid, GENOMAD.out.virus)
            }
        }

        // ---------------------------------------------------------------- summary, versions, MultiQC
        SUMMARY(ch_summary.collect())
        ch_versions = ch_versions.mix(SUMMARY.out.versions)
        SOFTWARE_VERSIONS(
            ch_versions.unique { f -> f.text }.collect(),
            [workflow.manifest.version, nextflow.version.toString(), workflow.profile])
        MULTIQC(ch_mqc.mix(SUMMARY.out.mqc.flatten(), SOFTWARE_VERSIONS.out.mqc).collect(),
                file("${projectDir}/assets/multiqc_config.yml", checkIfExists: true))
    }
}
