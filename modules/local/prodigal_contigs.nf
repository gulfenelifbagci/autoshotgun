// Genes on ALL contigs of one assembly (no length filter; -p meta: mixed community), for the contig-level ARG search
process PRODIGAL_CONTIGS {
    tag "${meta.id}"
    label 'process_single'

    conda 'bioconda::prodigal=2.6.3 conda-forge::pigz=2.6'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/10/1002f40f4e92c0ba2997f63be327489c8593ba96e6d470679d5857c467bd180d/data'
        : 'community.wave.seqera.io/library/prodigal_pigz:27b5cdb2d516f347' }"

    input:
    tuple val(meta), path(contigs)

    output:
    tuple val(meta), path("${meta.id}_proteins.faa"), emit: faa
    path 'versions.yml'                             , emit: versions

    script:
    """
    prodigal -i ${contigs} -a ${meta.id}_proteins.faa -o /dev/null -p meta -q

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        prodigal: \$(prodigal -v 2>&1 | grep -oE 'V[0-9.]+' | sed 's/V//')
    END_VERSIONS
    """

    stub:
    """
    printf '>NODE_1_length_3000_cov_10.0_1 # 1 # 3 # 1\\nMKV\\n' > ${meta.id}_proteins.faa
    printf '"${task.process}":\\n    prodigal: stub\\n' > versions.yml
    """
}
