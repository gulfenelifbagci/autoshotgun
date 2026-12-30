/*
 * READ_PROFILING: clean reads -> species and functional profiles (no assembly)
 *
 *   METAPHLAN        species profile per sample (MetaPhlAn 4)
 *   METAPHLAN_MERGE  all samples in one table (all ranks, and species only)
 *   HUMANN           gene families and pathways per sample, reusing the MetaPhlAn profile (HUMAnN 3)
 *   HUMANN_JOIN      all samples joined, CPM and relative abundance, KEGG Orthology (with --humann_utility_db)
 *
 * Called only with --metaphlan_db. HUMAnN needs --humann_nucleotide_db and --humann_protein_db as well.
 */

include { METAPHLAN       } from '../../modules/local/metaphlan'
include { METAPHLAN_MERGE } from '../../modules/local/metaphlan_merge'
include { HUMANN          } from '../../modules/local/humann'
include { HUMANN_JOIN     } from '../../modules/local/humann_join'
include { dbOrNull        } from './utils_autoshotgun'

workflow READ_PROFILING {
    take:
    ch_clean    // channel: [meta, [R1, R2]]
    no_file     // assets/NO_FILE: placeholder for an optional input

    main:
    def ch_versions = channel.empty()

    METAPHLAN(ch_clean, dbOrNull(params.metaphlan_db))
    METAPHLAN_MERGE(METAPHLAN.out.profile.map { _m, p -> p }.collect())
    ch_versions = ch_versions.mix(METAPHLAN.out.versions, METAPHLAN_MERGE.out.versions)
    if (params.humann_nucleotide_db && params.humann_protein_db && !params.skip_humann) {
        HUMANN(ch_clean.join(METAPHLAN.out.profile), dbOrNull(params.humann_nucleotide_db), dbOrNull(params.humann_protein_db))
        HUMANN_JOIN(HUMANN.out.tables.map { _m, t -> t }.flatten().collect(),
                    params.humann_utility_db ? dbOrNull(params.humann_utility_db) : no_file)
        ch_versions = ch_versions.mix(HUMANN.out.versions, HUMANN_JOIN.out.versions)
    }

    emit:
    versions = ch_versions
}
