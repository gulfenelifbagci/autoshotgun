process GTDBTK_CLASSIFY {
    label 'process_high_memory'
    publishDir "${params.outdir}/mags/gtdbtk", mode: params.publish_dir_mode

    conda 'bioconda::gtdbtk=2.8.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/gtdbtk:2.8.0--pyhdfd78af_0'
        : 'quay.io/biocontainers/gtdbtk:2.8.0--pyhdfd78af_0' }"

    input:
    path mags, stageAs: 'mags/*'
    path db

    output:
    path 'gtdbtk.*.summary.tsv', emit: summary
    path 'gtdbtk.log'          , emit: log
    path 'versions.yml'        , emit: versions

    script:
    """
    # the data folder is the one that contains metadata/ (works for any unpacked release folder name)
    export GTDBTK_DATA_PATH="\$(find -L ${db} -maxdepth 3 -name metadata -type d -exec dirname {} \\; | head -1)"
    mkdir -p tmp
    gtdbtk classify_wf --genome_dir mags -x fa --out_dir out --cpus ${task.cpus} \\
        --pplacer_cpus ${params.gtdbtk_pplacer_cpus} --tmpdir tmp
    # summary files are in out/ or out/classify/ depending on the version
    find out -name 'gtdbtk.*.summary.tsv' -exec cp {} . \\;
    cp out/gtdbtk.log gtdbtk.log

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        gtdbtk: \$(gtdbtk --version 2>&1 | grep -oE 'version [0-9.]+' | head -1 | sed 's/version //')
        gtdb_release: \$(cat \$GTDBTK_DATA_PATH/metadata/metadata.txt 2>/dev/null | grep -m1 -i version | sed 's/.*=//' || echo unknown)
    END_VERSIONS
    """

    stub:
    """
    printf 'user_genome\\tclassification\\tclosest_genome_ani\\n' > gtdbtk.bac120.summary.tsv
    for f in mags/*.fa; do printf '%s\\td__Bacteria;p__Bacillota;c__;o__;f__;g__Genus;s__Genus species\\t98.5\\n' "\$(basename \$f .fa)" >> gtdbtk.bac120.summary.tsv; done
    touch gtdbtk.log
    printf '"${task.process}":\\n    gtdbtk: stub\\n' > versions.yml
    """
}
