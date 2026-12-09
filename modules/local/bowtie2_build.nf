process BOWTIE2_BUILD {
    tag "${meta.id}"
    label 'process_medium'

    conda 'bioconda::bowtie2=2.5.5 bioconda::htslib=1.24 bioconda::samtools=1.24 conda-forge::pigz=2.8'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/70/7093a62c894ad3337cabda5efadce78a3ecdb5ba34cf8646743c6d43d8c4b77d/data'
        : 'community.wave.seqera.io/library/bowtie2_htslib_samtools_pigz:e1c7af09e1513a6c' }"

    input:
    tuple val(meta), path(contigs)

    output:
    tuple val(meta), path('index'), emit: index
    path 'versions.yml'           , emit: versions

    script:
    """
    mkdir index
    bowtie2-build --threads ${task.cpus} -q ${contigs} index/${meta.id}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        bowtie2: \$(bowtie2 --version 2>&1 | head -1 | sed 's/^.*version //')
    END_VERSIONS
    """

    stub:
    """
    mkdir index; touch index/${meta.id}.1.bt2
    printf '"${task.process}":\\n    bowtie2: stub\\n' > versions.yml
    """
}
