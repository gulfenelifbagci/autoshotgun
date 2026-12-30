/*
 * MAG_ANALYSIS: DAS Tool bins of all samples -> quality-checked MAGs and what they carry
 *
 *   CHECKM2          completeness and contamination of every bin
 *   MAG_FILTER       MIMAG tiers: HQ and MQ MAGs kept, low-quality bins dropped
 *   GTDBTK_CLASSIFY  GTDB taxonomy                                  (with --gtdbtk_db)
 *   DREP             species clusters at 95 % ANI, one representative each
 *   COVERM           abundance of each representative in each sample
 *   GTDBTK_ALIGN, IQTREE   bac120 marker-gene tree of the representatives  (with --gtdbtk_db)
 *   PRODIGAL_MAGS    genes and proteins of every MAG
 *   AMRFINDER        resistance genes and point mutations           (with --amrfinder_db)
 *   DBCAN            CAZymes                                        (with --run_dbcan and --dbcan_db)
 *   EGGNOG_MAPPER    functional annotation, KEGG included           (with --run_eggnog and --eggnog_db)
 *
 * Called only with --checkm2_db.
 */

include { CHECKM2         } from '../../modules/local/checkm2'
include { MAG_FILTER      } from '../../modules/local/mag_filter'
include { GTDBTK_CLASSIFY } from '../../modules/local/gtdbtk_classify'
include { DREP            } from '../../modules/local/drep'
include { COVERM          } from '../../modules/local/coverm'
include { GTDBTK_ALIGN    } from '../../modules/local/gtdbtk_align'
include { IQTREE          } from '../../modules/local/iqtree'
include { PRODIGAL_MAGS   } from '../../modules/local/prodigal_mags'
include { AMRFINDER       } from '../../modules/local/amrfinder'
include { DBCAN           } from '../../modules/local/dbcan'
include { EGGNOG_MAPPER   } from '../../modules/local/eggnog_mapper'
include { dbOrNull        } from './utils_autoshotgun'

workflow MAG_ANALYSIS {
    take:
    ch_dastool  // channel: [meta, [bin FASTA files]] per sample
    ch_clean    // channel: [meta, [R1, R2]] (for CoverM)
    no_file     // assets/NO_FILE: placeholder when GTDB-Tk does not run

    main:
    def ch_versions = channel.empty()
    def ch_mqc = channel.empty()
    def ch_summary = channel.empty()

    def ch_bins = ch_dastool.map { _m, b -> b }.flatten().collect()
    CHECKM2(ch_bins, dbOrNull(params.checkm2_db))
    MAG_FILTER(ch_bins, CHECKM2.out.report)
    def ch_mags = MAG_FILTER.out.hq.mix(MAG_FILTER.out.mq).flatten().collect()
    ch_versions = ch_versions.mix(CHECKM2.out.versions, MAG_FILTER.out.versions)
    ch_mqc = ch_mqc.mix(MAG_FILTER.out.mqc)
    ch_summary = ch_summary.mix(MAG_FILTER.out.quality, ch_mags.flatten())

    def ch_gtdb = channel.value(no_file)
    if (params.gtdbtk_db && !params.skip_taxonomy) {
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

    if (params.gtdbtk_db && !params.skip_taxonomy && !params.skip_tree) {
        GTDBTK_ALIGN(ch_reps, dbOrNull(params.gtdbtk_db))
        IQTREE(GTDBTK_ALIGN.out.msa)
        ch_versions = ch_versions.mix(GTDBTK_ALIGN.out.versions, IQTREE.out.versions)
    }

    PRODIGAL_MAGS(ch_mags)
    ch_versions = ch_versions.mix(PRODIGAL_MAGS.out.versions)
    if (params.amrfinder_db && !params.skip_resistome) {
        AMRFINDER(ch_mags, PRODIGAL_MAGS.out.faa, PRODIGAL_MAGS.out.gff, ch_gtdb, dbOrNull(params.amrfinder_db))
        ch_versions = ch_versions.mix(AMRFINDER.out.versions)
        ch_summary = ch_summary.mix(AMRFINDER.out.tsv.flatten())
    }
    if (params.run_dbcan && params.dbcan_db) {
        DBCAN(PRODIGAL_MAGS.out.faa, dbOrNull(params.dbcan_db))
        ch_versions = ch_versions.mix(DBCAN.out.versions)
        ch_summary = ch_summary.mix(DBCAN.out.overview)
    }
    if (params.run_eggnog && params.eggnog_db) {
        EGGNOG_MAPPER(PRODIGAL_MAGS.out.faa, dbOrNull(params.eggnog_db))
        ch_versions = ch_versions.mix(EGGNOG_MAPPER.out.versions)
        ch_summary = ch_summary.mix(EGGNOG_MAPPER.out.summary)
    }

    emit:
    versions = ch_versions
    mqc      = ch_mqc
    summary  = ch_summary
}
