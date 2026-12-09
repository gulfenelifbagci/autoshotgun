// Abundance of each species representative in one sample. Species-level alignment filters:
// >= 95 % identity over >= 75 % of the read. "unmapped" = reads not in any representative.
process COVERM {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/mags/coverm", mode: params.publish_dir_mode

    conda 'bioconda::coverm=0.8.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/coverm:0.8.0--h750ce8b_0'
        : 'quay.io/biocontainers/coverm:0.8.0--h750ce8b_0' }"

    input:
    tuple val(meta), path(reads), path(reps, stageAs: 'reps/*')

    output:
    path "${meta.id}_coverm.tsv", emit: tsv
    path 'versions.yml'         , emit: versions

    script:
    """
    export TMPDIR=\$PWD
    coverm genome -1 ${reads[0]} -2 ${reads[1]} --genome-fasta-directory reps -x fa \\
        --methods relative_abundance mean covered_fraction \\
        --min-read-percent-identity ${params.coverm_min_identity} --min-read-aligned-percent ${params.coverm_min_aligned} \\
        --threads ${task.cpus} --output-file ${meta.id}_coverm.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        coverm: \$(coverm --version | sed 's/coverm //')
    END_VERSIONS
    """

    stub:
    """
    printf 'Genome\\t${meta.id} Relative Abundance (%%)\\t${meta.id} Mean\\t${meta.id} Covered Fraction\\nunmapped\\t50\\t0\\t0\\n' > ${meta.id}_coverm.tsv
    printf '"${task.process}":\\n    coverm: stub\\n' > versions.yml
    """
}
