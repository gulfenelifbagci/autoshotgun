process FILTER_CONTIGS {
    tag "${meta.id}"
    label 'process_single'
    publishDir "${params.outdir}/assembly/contigs_ge${params.min_contig_len}", mode: params.publish_dir_mode, pattern: '*.tsv'

    conda 'bioconda::seqkit=2.13.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/29/297e985dd395d87f9089b314dbe685ddce59fa0770c4d1f5e1009bc7b6ec7a8d/data'
        : 'community.wave.seqera.io/library/seqkit:2.13.0--3bacfb68370dd835' }"

    input:
    tuple val(meta), path(contigs)

    output:
    tuple val(meta), path("${meta.id}_contigs_filtered.fa"), emit: contigs
    path "${meta.id}_contig_filter.tsv"                    , emit: stats
    path 'versions.yml'                                    , emit: versions

    script:
    """
    seqkit seq -m ${params.min_contig_len} ${contigs} > ${meta.id}_contigs_filtered.fa
    n_all=\$(grep -c '^>' ${contigs} || true)
    n_kept=\$(grep -c '^>' ${meta.id}_contigs_filtered.fa || true)
    printf 'sample\\tcontigs\\tcontigs_ge_${params.min_contig_len}\\n${meta.id}\\t%s\\t%s\\n' "\$n_all" "\$n_kept" > ${meta.id}_contig_filter.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        seqkit: \$(seqkit version | sed 's/seqkit v//')
    END_VERSIONS
    """

    stub:
    """
    cp ${contigs} ${meta.id}_contigs_filtered.fa
    printf 'sample\\tcontigs\\tcontigs_ge_${params.min_contig_len}\\n${meta.id}\\t1\\t1\\n' > ${meta.id}_contig_filter.tsv
    printf '"${task.process}":\\n    seqkit: stub\\n' > versions.yml
    """
}
