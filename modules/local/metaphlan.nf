process METAPHLAN {
    tag "${meta.id}"
    label 'process_high'
    publishDir "${params.outdir}/read_based/metaphlan", mode: params.publish_dir_mode, pattern: '*_profile.txt'

    conda 'bioconda::metaphlan=4.1.1'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/metaphlan:4.1.1--pyhdfd78af_0'
        : 'quay.io/biocontainers/metaphlan:4.1.1--pyhdfd78af_0' }"

    input:
    tuple val(meta), path(reads)
    path db

    output:
    tuple val(meta), path("${meta.id}_profile.txt"), emit: profile
    path 'versions.yml'                            , emit: versions

    script:
    """
    metaphlan ${reads[0]},${reads[1]} \\
        --input_type fastq \\
        --bowtie2db ${db} --index ${params.metaphlan_index} \\
        --nproc ${task.cpus} \\
        --bowtie2out ${meta.id}.bowtie2.bz2 \\
        --sample_id ${meta.id} \\
        -o ${meta.id}_profile.txt

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        metaphlan: \$(metaphlan --version 2>&1 | awk '{print \$3}')
        metaphlan_database: ${params.metaphlan_index}
        metaphlan_db: \$(db_version.sh ${db})
    END_VERSIONS
    """

    stub:
    """
    printf '#mpa_vJun23\\n#clade_name\\tNCBI_tax_id\\trelative_abundance\\tadditional_species\\nk__Bacteria\\t2\\t100.0\\t\\n' > ${meta.id}_profile.txt
    printf '"${task.process}":\\n    metaphlan: stub\\n' > versions.yml
    """
}
