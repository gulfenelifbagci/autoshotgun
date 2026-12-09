// Maximum-likelihood tree of the species representatives: best protein model (ModelFinder), 1000 ultrafast bootstraps
process IQTREE {
    label 'process_high'
    publishDir "${params.outdir}/mags/tree", mode: params.publish_dir_mode

    conda 'bioconda::iqtree=3.1.4'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/iqtree:3.1.4--h8471819_0'
        : 'quay.io/biocontainers/iqtree:3.1.4--h8471819_0' }"

    input:
    path msa

    output:
    path 'mags_bac120.treefile', emit: tree, optional: true
    path 'mags_bac120.{iqtree,log}', emit: log, optional: true
    path 'tree_note.txt'       , emit: note
    path 'versions.yml'        , emit: versions

    script:
    """
    # leave out sequences with < 10 % of the alignment filled (too few marker genes found)
    zcat ${msa} | awk 'BEGIN {RS = ">"; ORS = ""} NR > 1 {
        n = split(\$0, l, "\\n"); s = ""; for (i = 2; i <= n; i++) s = s l[i]
        gaps = gsub(/[-X]/, "&", s); filled = 1 - gaps / (length(s) > 0 ? length(s) : 1)
        if (filled >= 0.10) print ">" l[1] "\\n" s "\\n"; else print l[1] "\\n" > "left_out.txt" }' > msa_filtered.faa
    n=\$(grep -c '^>' msa_filtered.faa || true)
    IQ=\$(command -v iqtree3 || command -v iqtree)
    if [ \$n -lt 4 ]; then
        echo "Only \$n genomes with enough marker sequence: a tree needs at least 4." > tree_note.txt
    else
        \$IQ -s msa_filtered.faa -st AA -m MFP -B 1000 -T ${task.cpus} --seed ${params.seed} --prefix mags_bac120
        echo "Tree of \$n species representatives; model: \$(grep -m1 'Best-fit model' mags_bac120.iqtree | sed 's/.*: //')" > tree_note.txt
    fi
    if [ -s left_out.txt ]; then echo "Left out (too little marker sequence): \$(tr '\\n' ' ' < left_out.txt)" >> tree_note.txt; fi

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        iqtree: \$(\$IQ --version 2>&1 | grep -oE 'version [0-9.]+' | head -1 | sed 's/version //')
    END_VERSIONS
    """

    stub:
    """
    echo "(a,b,(c,d));" > mags_bac120.treefile; touch mags_bac120.iqtree mags_bac120.log
    echo "stub" > tree_note.txt
    printf '"${task.process}":\\n    iqtree: stub\\n' > versions.yml
    """
}
