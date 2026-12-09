// Contig-level ARGs: every protein vs CARD, best hit, identity >= 70 %, e-value <= 1e-5
process CARD_SEARCH {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/contig_args/diamond", mode: params.publish_dir_mode

    conda 'bioconda::diamond=2.2.1'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/diamond:2.2.1--he361c42_0'
        : 'quay.io/biocontainers/diamond:2.2.1--he361c42_0' }"

    input:
    tuple val(meta), path(faa)
    path dmnd

    output:
    path "${meta.id}_card.tsv", emit: hits
    path 'versions.yml'       , emit: versions

    script:
    // columns: protein, CARD hit, % identity, alignment length, protein length, CARD protein length, e-value, bitscore
    """
    diamond blastp -q ${faa} -d ${dmnd} -o ${meta.id}_card.tsv --threads ${task.cpus} \\
        --id ${params.card_identity} --evalue ${params.card_evalue} --max-target-seqs 1 --max-hsps 1 \\
        --outfmt 6 qseqid sseqid pident length qlen slen evalue bitscore

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        diamond: \$(diamond --version 2>&1 | sed 's/diamond version //')
    END_VERSIONS
    """

    stub:
    """
    printf 'NODE_1_length_3000_cov_10.0_1\\tgb|X|ARO:3000194|tetW\\t95.0\\t600\\t640\\t640\\t1e-100\\t1000\\n' > ${meta.id}_card.tsv
    printf '"${task.process}":\\n    diamond: stub\\n' > versions.yml
    """
}
