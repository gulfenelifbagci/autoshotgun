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
    //
    // One row per protein, but DIAMOND does not pick it. `--max-target-seqs 1` applies the limit while the search is
    // still running, ranking candidates by their UNGAPPED extension score, so the best alignment can be thrown away
    // before it is ever computed; DIAMOND's manual says plainly that no guarantee of consistency can be given, and
    // that the top hit can change with this setting. The search therefore runs at DIAMOND's own default of 25
    // targets, and the best hit is chosen here by a rule that is written down and always gives the same answer:
    //   1. highest bit score  - the standard meaning of "best hit"; weighs alignment length and quality together
    //   2. lowest e-value     - the bit score is printed to one decimal, so this separates hits that only look equal
    //   3. first accession    - a real tie has to break somewhere; alphabetical is arbitrary but never changes
    // --query-cover drops hits that cover only a fragment of the protein (a 38 aa match to a 500 aa protein was
    // being reported as a resistance gene). --block-size and --algo are fixed because DIAMOND documents that
    // results differ between their settings, and both were being chosen for us.
    """
    diamond blastp -q ${faa} -d ${dmnd} --threads ${task.cpus} \\
        --id ${params.card_identity} --query-cover ${params.card_query_cover} --evalue ${params.card_evalue} \\
        --max-target-seqs 25 --max-hsps 1 --block-size 2.0 --algo 0 \\
        --outfmt 6 qseqid sseqid pident length qlen slen evalue bitscore \\
        | LC_ALL=C sort -t \$'\\t' -k1,1 -k8,8gr -k7,7g -k2,2 \\
        | awk -F'\\t' '!seen[\$1]++' > ${meta.id}_card.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        diamond: \$(diamond --version 2>&1 | sed 's/diamond version //')
        card_db: \$(db_version.sh ${dmnd})
    END_VERSIONS
    """

    stub:
    """
    printf 'NODE_1_length_3000_cov_10.0_1\\tgb|X|ARO:3000194|tetW\\t95.0\\t600\\t640\\t640\\t1e-100\\t1000\\n' > ${meta.id}_card.tsv
    printf '"${task.process}":\\n    diamond: stub\\n' > versions.yml
    """
}
