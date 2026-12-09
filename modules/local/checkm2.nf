// Completeness and contamination of every DAS Tool bin, all samples in one run
process CHECKM2 {
    label 'process_high'
    publishDir "${params.outdir}/mags/checkm2", mode: params.publish_dir_mode, pattern: '*.tsv'

    // scikit-learn 1.6.1: CheckM2's models were saved with it; newer versions warn that results may be invalid
    conda 'bioconda::checkm2=1.1.0 conda-forge::keras=3.9.0 conda-forge::numpy=1.26.4 conda-forge::pandas=2.2.3 conda-forge::python=3.12.9 conda-forge::scikit-learn=1.6.1 conda-forge::scipy=1.15.2 conda-forge::tensorflow=2.17.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/0a/0af812c983aeffc99c0fca9ed2c910816b2ddb9a9d0dcad7b87dab0c9c08a16f/data'
        : 'community.wave.seqera.io/library/checkm2:1.1.0--60f287bc25d7a10d' }"

    input:
    path bins, stageAs: 'bins/*'
    path db

    output:
    path 'checkm2_quality_report.tsv', emit: report
    path 'versions.yml'              , emit: versions

    script:
    """
    checkm2 predict --threads ${task.cpus} --input bins -x fa --output-directory out \\
        --database_path ${db} --remove_intermediates
    cp out/quality_report.tsv checkm2_quality_report.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        checkm2: \$(checkm2 --version 2>&1 | tail -1)
        checkm2_database: \$(basename ${db})
    END_VERSIONS
    """

    stub:
    """
    printf 'Name\\tCompleteness\\tContamination\\tCompleteness_Model_Used\\tTranslation_Table_Used\\tCoding_Density\\tContig_N50\\tAverage_Gene_Length\\tGenome_Size\\tGC_Content\\tTotal_Coding_Sequences\\tTotal_Contigs\\tMax_Contig_Length\\tAdditional_Notes\\n' > checkm2_quality_report.tsv
    for f in bins/*.fa; do printf '%s\\t95.0\\t1.0\\tNeural Network\\t11\\t0.9\\t10000\\t300\\t3000000\\t0.45\\t2900\\t100\\t50000\\tNone\\n' "\$(basename \$f .fa)" >> checkm2_quality_report.tsv; done
    printf '"${task.process}":\\n    checkm2: stub\\n' > versions.yml
    """
}
