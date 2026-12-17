/*
 * ASSEMBLY: clean reads -> contigs, one assembly per sample
 *
 *   METASPADES      assembly per sample (resumes from SPAdes' last checkpoint after a stopped attempt)
 *   METAQUAST       assembly statistics of all samples in one report
 *   FILTER_CONTIGS  contigs >= --min_contig_len (2 kb) for binning
 *
 * Called unless --skip_assembly.
 */

include { METASPADES     } from '../../modules/local/metaspades'
include { METAQUAST      } from '../../modules/local/metaquast'
include { FILTER_CONTIGS } from '../../modules/local/filter_contigs'

workflow ASSEMBLY {
    take:
    ch_clean    // channel: [meta, [R1, R2]]

    main:
    // SPAdes working folders that survive a stopped attempt (see modules/local/metaspades.nf)
    def spades_checkpoints = file("${workflow.workDir}/spades_checkpoints")
    spades_checkpoints.mkdirs()
    METASPADES(ch_clean, spades_checkpoints.toString())
    METAQUAST(METASPADES.out.contigs
        .toSortedList { a, b -> a[0].id <=> b[0].id }
        .map { list -> [list.collect { x -> x[0].id }, list.collect { x -> x[1] }] })
    FILTER_CONTIGS(METASPADES.out.contigs)

    emit:
    contigs_all = METASPADES.out.contigs     // channel: [meta, contigs.fa.gz], every contig (for the contig-level ARG search)
    contigs     = FILTER_CONTIGS.out.contigs // channel: [meta, contigs], >= 2 kb (for binning)
    versions    = METASPADES.out.versions.mix(METAQUAST.out.versions, FILTER_CONTIGS.out.versions)
    mqc         = METAQUAST.out.report
    summary     = FILTER_CONTIGS.out.stats
}
