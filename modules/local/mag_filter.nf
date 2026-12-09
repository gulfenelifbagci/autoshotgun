// MIMAG tiers from CheckM2: HQ (completeness > 90, contamination < 5) and MQ (>= 50, < 10); low quality is left out
process MAG_FILTER {
    label 'process_single'
    publishDir "${params.outdir}/mags", mode: params.publish_dir_mode

    conda 'bioconda::multiqc=1.35'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/c8/c8e346f4f6080eadf1253505e6ff09ef004454fc18e8d672006fd7b222cc412e/data'
        : 'community.wave.seqera.io/library/multiqc:1.35--c17fb751507e9dfc' }"

    input:
    path bins, stageAs: 'bins/*'
    path report

    output:
    path 'HQ/*.fa'           , emit: hq, optional: true
    path 'MQ/*.fa'           , emit: mq, optional: true
    path 'mag_quality.tsv'   , emit: quality
    path 'mags_per_sample_mqc.tsv', emit: mqc
    path 'versions.yml'      , emit: versions

    script:
    """
    mag_filter.py --report ${report} --bins bins --outdir . \\
        --hq-completeness ${params.hq_completeness} --hq-contamination ${params.hq_contamination} \\
        --mq-completeness ${params.mq_completeness} --mq-contamination ${params.mq_contamination}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        python: \$(python3 --version | sed 's/Python //')
    END_VERSIONS
    """

    stub:
    // the real (Python-only) script also runs in stub mode, so CI checks the tables
    """
    mag_filter.py --report ${report} --bins bins --outdir . \\
        --hq-completeness ${params.hq_completeness} --hq-contamination ${params.hq_contamination} \\
        --mq-completeness ${params.mq_completeness} --mq-contamination ${params.mq_contamination}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        python: \$(python3 --version | sed 's/Python //')
    END_VERSIONS
    """

}
