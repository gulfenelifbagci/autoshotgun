/*
 * READ_PREPARATION: raw FASTQ -> clean read pairs
 *
 *   PREPARE_READS   join the runs of each sample, check MD5 sums and R1/R2 read counts
 *   FASTQC_RAW      quality report of the joined reads
 *   TRIMMOMATIC     adapter and quality trimming (pairs only)
 *   FASTQC_TRIMMED  quality report after trimming
 *   MINIMAP2_INDEX  host index, built once from --host_fasta (skipped when an .mmi index is given)
 *   HOST_REMOVAL    keep pairs with both reads unmapped to the host
 *   FASTQC_CLEAN    quality report of the reads used by every later step
 *
 * Host removal runs only with --host_fasta and without --skip_host_removal; otherwise the trimmed reads are the clean reads.
 */

include { PREPARE_READS            } from '../../modules/local/prepare_reads'
include { FASTQC as FASTQC_RAW     } from '../../modules/local/fastqc'
include { FASTQC as FASTQC_TRIMMED } from '../../modules/local/fastqc'
include { FASTQC as FASTQC_CLEAN   } from '../../modules/local/fastqc'
include { TRIMMOMATIC              } from '../../modules/local/trimmomatic'
include { MINIMAP2_INDEX           } from '../../modules/local/minimap2_index'
include { HOST_REMOVAL             } from '../../modules/local/host_removal'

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

    emit:
    reads    = ch_clean      // channel: [meta, [R1, R2]], the reads used by every later step
    versions = ch_versions
    mqc      = ch_mqc
    summary  = ch_summary
}
