/*
 * CONTIG_ANNOTATION: every assembled contig (not only those in MAGs)
 *
 *   PRODIGAL_CONTIGS  genes on all contigs
 *   CARD_PREPARE      DIAMOND database of the CARD protein homolog models  } with --card_db
 *   CARD_SEARCH       proteins vs CARD; the summary places each hit in a   }
 *                     MAG, on an unbinned contig or on a short contig
 *   GENOMAD           plasmid and virus contigs                           (with --genomad_db)
 *
 * Called unless --skip_assembly. Most ARGs sit on short or unbinned contigs (plasmids, phages),
 * so a search of the MAGs alone misses them.
 */

include { PRODIGAL_CONTIGS } from '../../modules/local/prodigal_contigs'
include { CARD_PREPARE     } from '../../modules/local/card_prepare'
include { CARD_SEARCH      } from '../../modules/local/card_search'
include { GENOMAD          } from '../../modules/local/genomad'
include { dbOrNull         } from './utils_autoshotgun'

workflow CONTIG_ANNOTATION {
    take:
    ch_contigs  // channel: [meta, contigs.fa.gz], every contig of each sample

    main:
    def ch_versions = channel.empty()
    def ch_summary = channel.empty()

    if (params.card_db && !params.skip_resistome) {
        PRODIGAL_CONTIGS(ch_contigs)
        CARD_PREPARE(dbOrNull(params.card_db))
        CARD_SEARCH(PRODIGAL_CONTIGS.out.faa, CARD_PREPARE.out.dmnd)
        ch_versions = ch_versions.mix(PRODIGAL_CONTIGS.out.versions, CARD_PREPARE.out.versions, CARD_SEARCH.out.versions)
        ch_summary = ch_summary.mix(CARD_SEARCH.out.hits, CARD_PREPARE.out.aro)
    }
    if (params.genomad_db && !params.skip_mobile_elements) {
        GENOMAD(ch_contigs, dbOrNull(params.genomad_db))
        ch_versions = ch_versions.mix(GENOMAD.out.versions)
        ch_summary = ch_summary.mix(GENOMAD.out.plasmid, GENOMAD.out.virus)
    }

    emit:
    versions = ch_versions
    summary  = ch_summary
}
