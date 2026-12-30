// Carbohydrate-active enzymes (CAZymes) of all MAGs in one run; protein names are prefixed "MAG::"
process DBCAN {
    label 'process_high'
    publishDir "${params.outdir}/mags/dbcan", mode: params.publish_dir_mode

    conda 'bioconda::dbcan=5.2.9 conda-forge::pandas=3.0.6'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/31/31670e6b98b85351cf6263be7519e4e93e513d76a06e0c8f2e82a930e67dbd17/data'
        : 'community.wave.seqera.io/library/dbcan_pandas:617c1839ee862102' }"

    input:
    path faa, stageAs: 'faa/*'
    path db

    output:
    path 'dbcan_overview.tsv', emit: overview
    path 'versions.yml'      , emit: versions

    script:
    """
    for f in faa/*.faa; do
        m=\$(basename \$f .faa)
        awk -v m=\$m '/^>/ {split(substr(\$0, 2), a, " "); print ">" m "::" a[1]; next} {gsub(/\\*/, ""); print}' \$f
    done > all_proteins.faa
    run_dbcan CAZyme_annotation --mode protein --input_raw_data all_proteins.faa --output_dir run \\
        --db_dir ${db} --methods diamond,hmm,dbCANsub --threads ${task.cpus}
    cp run/overview.tsv dbcan_overview.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        dbcan: \$(run_dbcan version 2>&1 | grep -oE '[0-9]+\\.[0-9]+\\.[0-9]+' | tail -1)
        dbcan_db: \$(db_version.sh ${db})
    END_VERSIONS
    """

    stub:
    """
    printf 'Gene ID\\tEC#\\tdbCAN_hmm\\tdbCAN_sub\\tDIAMOND\\t#ofTools\\tRecommend Results\\n' > dbcan_overview.tsv
    printf '"${task.process}":\\n    dbcan: stub\\n' > versions.yml
    """
}
