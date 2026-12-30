/*
 * AUTOSHOTGUN: the whole pipeline, one subworkflow per stage.
 *
 *   READ_PREPARATION   reads -> clean reads (runs joined, trimmed, host removed)
 *   READ_PROFILING     clean reads -> MetaPhlAn species profile, HUMAnN functional profile
 *   ASSEMBLY           clean reads -> contigs per sample (all, and >= 2 kb for binning)
 *   BINNING            contigs + every sample's reads -> DAS Tool bins
 *   MAG_ANALYSIS       bins -> HQ/MQ MAGs, taxonomy, species clusters, abundance, tree, AMR, CAZymes
 *   CONTIG_ANNOTATION  all contigs -> CARD hits (in MAG / unbinned / short contig), plasmids and viruses
 *
 * Each subworkflow emits three side channels that are collected here:
 *   versions  versions.yml of every task          -> SOFTWARE_VERSIONS
 *   mqc       files read by MultiQC               -> MULTIQC
 *   summary   tables joined into summary/*.tsv    -> SUMMARY
 */

include { READ_PREPARATION  } from '../subworkflows/local/read_preparation'
include { READ_PROFILING    } from '../subworkflows/local/read_profiling'
include { ASSEMBLY          } from '../subworkflows/local/assembly'
include { BINNING           } from '../subworkflows/local/binning'
include { MAG_ANALYSIS      } from '../subworkflows/local/mag_analysis'
include { CONTIG_ANNOTATION } from '../subworkflows/local/contig_annotation'
include { SUMMARY           } from '../modules/local/summary'
include { SOFTWARE_VERSIONS } from '../modules/local/software_versions'
include { MULTIQC           } from '../modules/local/multiqc'

workflow AUTOSHOTGUN {
    take:
    samples     // list: [meta, [R1 files], [R2 files]] per sample, from readSamplesheet()
    metadata    // text of sample_metadata.tsv (extra samplesheet columns), or null

    main:
    def no_file = file("${projectDir}/assets/NO_FILE", checkIfExists: true)
    def ch_versions = channel.empty()
    def ch_mqc = channel.empty()
    def ch_summary = channel.empty()
    if (metadata) ch_summary = ch_summary.mix(channel.of(metadata).collectFile(name: 'sample_metadata.tsv'))

    // ---------------------------------------------------------------- reads
    READ_PREPARATION(channel.fromList(samples), no_file)
    def ch_clean = READ_PREPARATION.out.reads
    ch_versions = ch_versions.mix(READ_PREPARATION.out.versions)
    ch_mqc = ch_mqc.mix(READ_PREPARATION.out.mqc)
    ch_summary = ch_summary.mix(READ_PREPARATION.out.summary)

    // ---------------------------------------------------------------- read-based profiles
    if (params.metaphlan_db && !params.skip_metaphlan) {
        READ_PROFILING(ch_clean, no_file)
        ch_versions = ch_versions.mix(READ_PROFILING.out.versions)
    }

    // ---------------------------------------------------------------- assembly, binning, MAGs, contigs
    if (!params.skip_assembly) {
        ASSEMBLY(ch_clean)
        ch_versions = ch_versions.mix(ASSEMBLY.out.versions)
        ch_mqc = ch_mqc.mix(ASSEMBLY.out.mqc)
        ch_summary = ch_summary.mix(ASSEMBLY.out.summary)

        if (!params.skip_mags) {
            BINNING(ASSEMBLY.out.contigs, ch_clean, samples.size())
            ch_versions = ch_versions.mix(BINNING.out.versions)
            ch_mqc = ch_mqc.mix(BINNING.out.mqc)
            ch_summary = ch_summary.mix(BINNING.out.summary)

            if (params.checkm2_db) {
                MAG_ANALYSIS(BINNING.out.bins, ch_clean, no_file)
                ch_versions = ch_versions.mix(MAG_ANALYSIS.out.versions)
                ch_mqc = ch_mqc.mix(MAG_ANALYSIS.out.mqc)
                ch_summary = ch_summary.mix(MAG_ANALYSIS.out.summary)
            }
        }

        CONTIG_ANNOTATION(ASSEMBLY.out.contigs_all)
        ch_versions = ch_versions.mix(CONTIG_ANNOTATION.out.versions)
        ch_summary = ch_summary.mix(CONTIG_ANNOTATION.out.summary)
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
