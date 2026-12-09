// Joins everything known per MAG and per ARG hit into a few tables (bin/summarize.py)
process SUMMARY {
    label 'process_single'
    publishDir "${params.outdir}/summary", mode: params.publish_dir_mode, saveAs: { fn -> (fn.endsWith('_mqc.tsv') || fn == 'versions.yml') ? null : fn }

    conda 'bioconda::multiqc=1.35'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/c8/c8e346f4f6080eadf1253505e6ff09ef004454fc18e8d672006fd7b222cc412e/data'
        : 'community.wave.seqera.io/library/multiqc:1.35--c17fb751507e9dfc' }"

    input:
    path inputs, stageAs: 'inputs/*'

    output:
    path '*.tsv'        , emit: tables, optional: true
    path '*_mqc.tsv'    , emit: mqc   , optional: true
    path 'versions.yml' , emit: versions

    script:
    """
    summarize.py --inputs inputs --outdir . \\
        --min-contig-len ${params.min_contig_len} --whole-gene ${params.card_whole_gene}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        python: \$(python3 --version | sed 's/Python //')
    END_VERSIONS
    """

    stub:
    // the real (Python-only) script also runs in stub mode, so CI checks the tables
    """
    summarize.py --inputs inputs --outdir . \\
        --min-contig-len ${params.min_contig_len} --whole-gene ${params.card_whole_gene}

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        python: \$(python3 --version | sed 's/Python //')
    END_VERSIONS
    """

}
