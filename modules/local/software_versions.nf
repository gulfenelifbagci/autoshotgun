// All versions.yml files -> one table for MultiQC ("Software versions") and one YAML in pipeline_info/
process SOFTWARE_VERSIONS {
    label 'process_single'
    publishDir "${params.outdir}/pipeline_info", mode: params.publish_dir_mode, pattern: 'software_versions.yml'

    conda 'bioconda::multiqc=1.35'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/c8/c8e346f4f6080eadf1253505e6ff09ef004454fc18e8d672006fd7b222cc412e/data'
        : 'community.wave.seqera.io/library/multiqc:1.35--c17fb751507e9dfc' }"

    input:
    path versions, stageAs: 'versions/versions_*.yml'
    val workflow_info   // [pipeline version, Nextflow version, profile]

    output:
    path 'software_versions.yml'            , emit: yml
    path 'software_versions_mqc_versions.yml', emit: mqc

    script:
    """
    software_versions.py --dir versions --pipeline-version '${workflow_info[0]}' \\
        --nextflow-version '${workflow_info[1]}' --profile '${workflow_info[2]}'
    """

    stub:
    // the real (Python-only) script also runs in stub mode, so CI checks the tables
    """
    software_versions.py --dir versions --pipeline-version '${workflow_info[0]}' \\
        --nextflow-version '${workflow_info[1]}' --profile '${workflow_info[2]}'
    """

}
