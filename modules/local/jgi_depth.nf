// Depth table: one row per contig, one depth (+ variance) column per BAM, i.e. per sample
process JGI_DEPTH {
    tag "${meta.id}"
    label 'process_low'
    publishDir "${params.outdir}/binning/depth", mode: params.publish_dir_mode, pattern: '*.txt'

    conda 'bioconda::metabat2=2.17'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/metabat2:2.17--hd498684_0'
        : 'quay.io/biocontainers/metabat2:2.17--hd498684_0' }"

    input:
    tuple val(meta), path(bams), path(bais)

    output:
    tuple val(meta), path("${meta.id}_depth.txt"), emit: depth
    path 'versions.yml'                          , emit: versions

    script:
    """
    jgi_summarize_bam_contig_depths --outputDepth ${meta.id}_depth.txt ${(bams instanceof List ? bams : [bams]).sort { b -> b.name }.join(' ')}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        metabat2: \$(metabat2 --help 2>&1 | grep -oE 'version [0-9.]+' | head -1 | sed 's/version //')
    END_VERSIONS
    """

    stub:
    """
    printf 'contigName\\tcontigLen\\ttotalAvgDepth\\t${meta.id}.bam\\t${meta.id}.bam-var\\n' > ${meta.id}_depth.txt
    printf '"${task.process}":\\n    metabat2: stub\\n' > versions.yml
    """
}
