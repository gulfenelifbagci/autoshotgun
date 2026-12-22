/*
 * Helper functions used by main.nf before the workflow starts:
 *   helpMessage        --help text
 *   readSamplesheet    samplesheet -> one entry per sample (runs joined), with all checks
 *   sampleMetadata     extra samplesheet columns -> sample_metadata.tsv for the summary tables
 *   draftSamplesheet   --input <folder>: pair R1/R2 files and write a samplesheet to check
 *   stepPlan           lists the steps skipped because a database or switch is missing
 *   dbOrNull           a database path as a file, or null when it was not given
 *
 * Plain functions only (Nextflow strict syntax): no processes, no top-level statements.
 */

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

    TRUBA (-profile truba; README "Running on TRUBA", docs/truba.md):
      --truba_queue           Queue every step starts on; barbun/hamsi/orfoz: every step there   [${params.truba_queue}]
      --truba_escalate        Move a step SLURM proves too big for debug to a long queue          [${params.truba_escalate}]
      --truba_long_queues     Long queues compared with sbatch --test-only                        [${params.truba_long_queues}]
      --truba_queue_shapes    queue:cores per job:max MB per core of each long queue

    Every other setting has a fixed, documented default (docs/methods.md: "Settings used in every run").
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
    // Largest samples first: every step takes its samples in this order, so the longest assemblies start earliest,
    // and the last stage (CheckM2, GTDB-Tk, dRep), which waits for every sample, is not held up by a deep sample
    // that started last. Only the order changes: task hashes (-resume) and the summary tables (sorted by name) do not.
    def samples = bySample.collect { id, s ->
        [[id: id, runs: s.runs, md5_1: s.md5_1, md5_2: s.md5_2], s.r1, s.r2]
    }.sort { x -> -fastqBytes(x[1] + x[2]) }
    def multi = samples.findAll { x -> x[0].runs.size() > 1 }
    log.info "Samplesheet: ${samples.size()} samples from ${rows.size()} runs" +
        (multi ? "; joined: ${multi.collect { x -> "${x[0].id} (${x[0].runs.size()} runs)" }.join(', ')}" : '') +
        (samples.size() > 1 ? "; started largest first: ${samples.collect { x -> "${x[0].id} (${humanBytes(fastqBytes(x[1] + x[2]))})" }.join(', ')}" : '')
    if (samples.size() < 2 && !params.skip_assembly && params.binning_coverage == 'multi')
        log.warn "Only one sample: multi-sample coverage gives no benefit; binning uses this sample's own reads."
    return samples
}

// Total size of a sample's FASTQ files (0 for a file whose size cannot be read, e.g. a remote one)
def fastqBytes(files) {
    return files.sum { f -> try { f.size() as long } catch (Exception _e) { 0L } } as long
}

def humanBytes(long b) {
    return b >= 1073741824L ? String.format(Locale.US, '%.1f GB', b / 1073741824d)
         : (b >= 1048576L ? String.format(Locale.US, '%.0f MB', b / 1048576d) : String.format(Locale.US, '%.0f KB', b / 1024d))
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
