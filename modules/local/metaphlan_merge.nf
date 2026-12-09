process METAPHLAN_MERGE {
    label 'process_single'
    publishDir "${params.outdir}/read_based/metaphlan", mode: params.publish_dir_mode

    conda 'bioconda::metaphlan=4.1.1'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/metaphlan:4.1.1--pyhdfd78af_0'
        : 'quay.io/biocontainers/metaphlan:4.1.1--pyhdfd78af_0' }"

    input:
    path profiles

    output:
    path 'merged_abundance_table.txt', emit: table
    path 'merged_species_table.txt'  , emit: species
    path 'versions.yml'              , emit: versions

    script:
    """
    merge_metaphlan_tables.py ${profiles} > merged_abundance_table.txt
    # species rows only (s__ as the last rank), with the species name as row label
    grep -E "^clade_name|s__[^|]*\$" merged_abundance_table.txt | sed 's/^.*s__/s__/' > merged_species_table.txt

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        metaphlan: \$(metaphlan --version 2>&1 | awk '{print \$3}')
    END_VERSIONS
    """

    stub:
    """
    touch merged_abundance_table.txt merged_species_table.txt
    printf '"${task.process}":\\n    metaphlan: stub\\n' > versions.yml
    """
}
