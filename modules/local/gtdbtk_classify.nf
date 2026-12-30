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
    path 'gtdbtk.log'
    path 'versions.yml'        , emit: versions

    script:
    """
    # the data folder is the one that contains metadata/ (works for any unpacked release folder name)
    export GTDBTK_DATA_PATH="\$(find -L ${db} -maxdepth 3 -name metadata -type d -exec dirname {} \\; | head -1)"
    # Temporary files stay in the task folder (large; a node's /tmp is small), but GTDB-Tk is given a short
    # link to it: Python puts a socket file in that folder, and Linux allows such a path only 108 characters.
    # The task folder path is longer than that ("OSError: AF_UNIX path too long", TRUBA, Dec 2026).
    mkdir -p tmp
    short_tmp=/tmp/gtdbtk_\$\$_\$RANDOM
    ln -s "\$PWD/tmp" \$short_tmp
    trap 'rm -f '\$short_tmp EXIT
    gtdbtk classify_wf --genome_dir mags -x fa --out_dir out --cpus ${task.cpus} \\
        --pplacer_cpus ${params.gtdbtk_pplacer_cpus} --tmpdir \$short_tmp
    # summary files are in out/ or out/classify/ depending on the version
    find out -name 'gtdbtk.*.summary.tsv' -exec cp {} . \\;
    cp out/gtdbtk.log gtdbtk.log

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        gtdbtk: \$(gtdbtk --version 2>&1 | grep -oE 'version [0-9.]+' | head -1 | sed 's/version //')
        gtdb_release: \$(cat \$GTDBTK_DATA_PATH/metadata/metadata.txt 2>/dev/null | grep -m1 -i version | sed 's/.*=//' || echo unknown)
        gtdbtk_db: \$(db_version.sh ${db})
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
