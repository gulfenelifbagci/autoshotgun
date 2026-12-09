process MINIMAP2_INDEX {
    tag "${fasta.name}"
    label 'process_medium'
    publishDir "${params.outdir}/host_index", mode: params.publish_dir_mode, pattern: '*.mmi'   // reuse with --host_fasta host.mmi

    conda 'bioconda::minimap2=2.30'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/40/40a39951375e148d401c77e200777053cb628a4095bda598f7d41db08cbbfa4c/data'
        : 'community.wave.seqera.io/library/minimap2:2.30--dde6b0c5fbc82ebd' }"

    input:
    path fasta

    output:
    path 'host.mmi'    , emit: index
    path 'versions.yml', emit: versions

    script:
    """
    minimap2 -x sr -t ${task.cpus} -d host.mmi ${fasta}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        minimap2: \$(minimap2 --version)
    END_VERSIONS
    """

    stub:
    """
    touch host.mmi
    printf '"${task.process}":\\n    minimap2: stub\\n' > versions.yml
    """
}
