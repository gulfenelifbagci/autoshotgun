/*
 * BINNING: contigs + reads -> bins
 *
 *   BOWTIE2_BUILD  index of each sample's contigs (>= 2 kb)
 *   BOWTIE2_MAP    --binning_coverage multi: every sample's reads on every assembly; single: each sample's own reads
 *   JGI_DEPTH      contig depth per sample (MetaBAT2's jgi_summarize_bam_contig_depths)
 *   METABAT2, MAXBIN2, CONCOCT   three binners on the same coverage
 *   DASTOOL        best non-redundant set of bins from the three binners
 */

include { BOWTIE2_BUILD } from '../../modules/local/bowtie2_build'
include { BOWTIE2_MAP   } from '../../modules/local/bowtie2_map'
include { JGI_DEPTH     } from '../../modules/local/jgi_depth'
include { METABAT2      } from '../../modules/local/metabat2'
include { MAXBIN2       } from '../../modules/local/maxbin2'
include { CONCOCT       } from '../../modules/local/concoct'
include { DASTOOL       } from '../../modules/local/dastool'

workflow BINNING {
    take:
    ch_contigs  // channel: [meta, contigs >= 2 kb]
    ch_clean    // channel: [meta, [R1, R2]]
    n_samples   // number of samples: how many BAM files each assembly waits for in 'multi' mode

    main:
    // coverage: every sample's reads on every assembly ('multi'), or each sample's own reads ('single')
    BOWTIE2_BUILD(ch_contigs)
    def multi = params.binning_coverage == 'multi'
    def ch_pairs = multi
        ? BOWTIE2_BUILD.out.index.combine(ch_clean)
        : BOWTIE2_BUILD.out.index.join(ch_clean).map { m, idx, reads -> [m, idx, m, reads] }
    BOWTIE2_MAP(ch_pairs)
    def ch_bams = BOWTIE2_MAP.out.bam.groupTuple(size: multi ? n_samples : 1)
    JGI_DEPTH(ch_bams)

    def ch_contigs_depth = ch_contigs.join(JGI_DEPTH.out.depth)
    METABAT2(ch_contigs_depth)
    MAXBIN2(ch_contigs_depth)
    CONCOCT(ch_contigs.join(ch_bams))
    DASTOOL(ch_contigs.join(METABAT2.out.contig2bin).join(MAXBIN2.out.contig2bin).join(CONCOCT.out.contig2bin))

    emit:
    bins     = DASTOOL.out.bins     // channel: [meta, [bin FASTA files]]
    versions = BOWTIE2_BUILD.out.versions.mix(BOWTIE2_MAP.out.versions, JGI_DEPTH.out.versions,
                   METABAT2.out.versions, MAXBIN2.out.versions, CONCOCT.out.versions, DASTOOL.out.versions)
    mqc      = BOWTIE2_MAP.out.log
    summary  = DASTOOL.out.summary
}
