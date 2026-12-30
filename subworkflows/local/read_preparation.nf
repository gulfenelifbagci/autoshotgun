/*
 * READ_PREPARATION: raw FASTQ -> clean read pairs
 *
 *   PREPARE_READS   join the runs of each sample, check MD5 sums and R1/R2 read counts
 *   FASTQC_RAW      quality report of the joined reads
 *   FASTP           adapter and quality trimming (--trimmer fastp, the default)
 *   TRIMMOMATIC     adapter and quality trimming (--trimmer trimmomatic, for older studies)
 *   MINIMAP2_INDEX  one index of the host genome, PhiX174 and --contaminant_fasta
 *   HOST_REMOVAL    keep pairs where neither read maps to any of those
 *   FASTQC_CLEAN    quality report of the reads every later step uses
 *
 * Two FastQC runs, not three: fastp writes its own before/after report, and a report of the trimmed
 * reads would describe an intermediate that nothing downstream reads.
 */

include { PREPARE_READS          } from '../../modules/local/prepare_reads'
include { FASTQC as FASTQC_RAW   } from '../../modules/local/fastqc'
include { FASTQC as FASTQC_CLEAN } from '../../modules/local/fastqc'
include { FASTP                  } from '../../modules/local/fastp'
include { TRIMMOMATIC            } from '../../modules/local/trimmomatic'
include { MINIMAP2_INDEX         } from '../../modules/local/minimap2_index'
include { HOST_REMOVAL           } from '../../modules/local/host_removal'

workflow READ_PREPARATION {
    take:
    ch_samples  // channel: [meta, [R1 files], [R2 files]], one item per sample
    no_file     // assets/NO_FILE: placeholder for an optional input

    main:
    def ch_versions = channel.empty()
    def ch_mqc = channel.empty()
    def ch_summary = channel.empty()

    PREPARE_READS(ch_samples)
    def ch_raw = PREPARE_READS.out.reads
    FASTQC_RAW(ch_raw, 'raw')
    ch_versions = ch_versions.mix(PREPARE_READS.out.versions, FASTQC_RAW.out.versions)
    ch_mqc = ch_mqc.mix(FASTQC_RAW.out.zip.map { _m, z -> z }.flatten())
    ch_summary = ch_summary.mix(PREPARE_READS.out.stats)

    // ---- trimming ----
    // An adapter file is used when --adapters is a path. Otherwise Trimmomatic takes the named file
    // from its own adapter folder, while fastp reads the adapter off the overlap of the two reads.
    def adapter_file = params.adapters && params.adapters.toString().contains('/')
        ? file(params.adapters, checkIfExists: true)
        : no_file
    def ch_trimmed = null
    if (params.trimmer == 'trimmomatic') {
        TRIMMOMATIC(ch_raw, adapter_file)
        ch_trimmed = TRIMMOMATIC.out.reads
        ch_versions = ch_versions.mix(TRIMMOMATIC.out.versions)
        ch_mqc = ch_mqc.mix(TRIMMOMATIC.out.log)
    }
    else {
        FASTP(ch_raw, adapter_file)
        ch_trimmed = FASTP.out.reads
        ch_versions = ch_versions.mix(FASTP.out.versions)
        ch_mqc = ch_mqc.mix(FASTP.out.json)
    }

    // ---- contaminant removal: host genome, PhiX174 and --contaminant_fasta in one mapping pass ----
    def want_host = params.host_fasta && !params.skip_host_removal
    def host_is_index = want_host && params.host_fasta.toString().endsWith('.mmi')
    def want_phix = !params.skip_phix
    def ch_clean = ch_trimmed

    if (host_is_index) {
        if (want_phix || params.contaminant_fasta) {
            log.warn "--host_fasta is a prebuilt .mmi index, so PhiX and --contaminant_fasta cannot be added to it. " +
                     "Give the host genome as a FASTA to remove them in the same pass, or use --skip_phix to silence this."
        }
        HOST_REMOVAL(ch_trimmed, channel.value(file(params.host_fasta, checkIfExists: true)), channel.value(no_file))
        ch_clean = HOST_REMOVAL.out.reads
        ch_versions = ch_versions.mix(HOST_REMOVAL.out.versions)
        ch_summary = ch_summary.mix(HOST_REMOVAL.out.stats)
    }
    else if (want_host || want_phix || params.contaminant_fasta) {
        def host  = want_host ? file(params.host_fasta, checkIfExists: true) : no_file
        def phix  = want_phix ? file("${projectDir}/assets/contaminants/phix174.fa", checkIfExists: true) : no_file
        def extra = params.contaminant_fasta ? file(params.contaminant_fasta, checkIfExists: true) : no_file
        MINIMAP2_INDEX(host, phix, extra)
        HOST_REMOVAL(ch_trimmed, MINIMAP2_INDEX.out.index, MINIMAP2_INDEX.out.phix_ids)
        ch_clean = HOST_REMOVAL.out.reads
        ch_versions = ch_versions.mix(MINIMAP2_INDEX.out.versions, HOST_REMOVAL.out.versions)
        ch_summary = ch_summary.mix(HOST_REMOVAL.out.stats)
    }

    // the reads every later step uses, whatever ran above
    FASTQC_CLEAN(ch_clean, 'clean')
    ch_versions = ch_versions.mix(FASTQC_CLEAN.out.versions)
    ch_mqc = ch_mqc.mix(FASTQC_CLEAN.out.zip.map { _m, z -> z }.flatten())

    emit:
    reads    = ch_clean      // channel: [meta, [R1, R2]], the reads used by every later step
    versions = ch_versions
    mqc      = ch_mqc
    summary  = ch_summary
}
