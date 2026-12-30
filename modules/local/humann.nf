// HUMAnN 3.9 reuses the MetaPhlAn profile, so MetaPhlAn is not run twice.
// HUMAnN ignores read pairing: R1 and R2 are joined into one file.
process HUMANN {
    tag "${meta.id}"
    label 'process_high'
    publishDir path: { "${params.outdir}/read_based/humann/${meta.id}" }, mode: params.publish_dir_mode, pattern: '*.{tsv,log}'

    conda 'bioconda::humann=3.9 bioconda::metaphlan=4.1.1 bioconda::diamond=2.0.15 conda-forge::glpk'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/humann:3.9--py312hdfd78af_2'
        : 'quay.io/biocontainers/humann:3.9--py312hdfd78af_2' }"

    input:
    tuple val(meta), path(reads), path(profile)
    path nucleotide_db
    path protein_db

    output:
    tuple val(meta), path("${meta.id}_{genefamilies,pathabundance,pathcoverage}.tsv"), emit: tables
    path "${meta.id}_humann.log"
    path 'versions.yml'                                                              , emit: versions

    script:
    """
    cat ${reads[0]} ${reads[1]} > ${meta.id}_joined.fastq.gz
    humann --input ${meta.id}_joined.fastq.gz \\
        --output . \\
        --output-basename ${meta.id} \\
        --taxonomic-profile ${profile} \\
        --nucleotide-database ${nucleotide_db} \\
        --protein-database ${protein_db} \\
        --threads ${task.cpus} \\
        --memory-use maximum \\
        --remove-temp-output \\
        --o-log ${meta.id}_humann.log
    rm ${meta.id}_joined.fastq.gz

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        humann: \$(humann --version 2>&1 | grep -oE 'v[0-9]+([.][0-9]+)+' | head -1 | sed 's/v//')
        diamond: \$(diamond --version 2>&1 | grep -oE '[0-9]+([.][0-9]+)+' | head -1)
        humann_chocophlan: \$(db_version.sh ${nucleotide_db})
        humann_uniref: \$(db_version.sh ${protein_db})
    END_VERSIONS
    """

    stub:
    """
    for t in genefamilies pathabundance pathcoverage; do printf '# Gene Family\\t${meta.id}\\nUNMAPPED\\t1\\n' > ${meta.id}_\${t}.tsv; done
    touch ${meta.id}_humann.log
    printf '"${task.process}":\\n    humann: stub\\n' > versions.yml
    """
}
