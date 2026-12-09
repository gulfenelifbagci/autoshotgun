process MAXBIN2 {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/binning/maxbin2", mode: params.publish_dir_mode, pattern: '*.{tsv,log}'

    conda 'bioconda::maxbin2=2.2.7'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/maxbin2:2.2.7--he1b5a44_2'
        : 'quay.io/biocontainers/maxbin2:2.2.7--he1b5a44_2' }"

    input:
    tuple val(meta), path(contigs), path(depth)

    output:
    tuple val(meta), path("${meta.id}_maxbin2.tsv"), emit: contig2bin
    path "${meta.id}_maxbin2.log"                  , emit: log
    path 'versions.yml'                            , emit: versions

    script:
    """
    # one 2-column abundance file per sample (contig, depth): depth table columns 4, 6, 8, ...
    mkdir abund
    ncol=\$(head -1 ${depth} | awk -F'\\t' '{print NF}')
    for ((c = 4; c <= ncol; c += 2)); do
        name=\$(head -1 ${depth} | cut -f\$c | sed 's/\\.bam\$//')
        tail -n +2 ${depth} | cut -f1,\$c > abund/\$name.txt
    done
    ls \$PWD/abund/*.txt > abund_list.txt

    # run inside its own folder: MaxBin2 writes temporary files to the working directory
    mkdir run
    set +e
    (cd run && run_MaxBin.pl -contig ../${contigs} -abund_list ../abund_list.txt -out maxbin2 \\
        -thread ${task.cpus} -min_contig_length ${params.metabat_min_contig}) > ${meta.id}_maxbin2.log 2>&1
    status=\$?
    set -e
    if [ \$status -ne 0 ] || [ ! -s run/maxbin2.summary ]; then
        # too few marker genes in a small sample: MaxBin2 stops without bins, which is a result
        if grep -qiE "cannot be binned|marker gene number" ${meta.id}_maxbin2.log run/maxbin2.log 2>/dev/null; then
            echo "MaxBin2: too few marker genes, 0 bins (a result, not an error)"
        else
            echo "MaxBin2 failed for ${meta.id} (exit \$status):" >&2; tail -20 ${meta.id}_maxbin2.log >&2; exit 1
        fi
    fi
    : > ${meta.id}_maxbin2.tsv
    for f in run/*.fasta; do
        [ -e "\$f" ] || continue
        b=\$(basename \$f .fasta)
        grep '^>' \$f | sed 's/^>//; s/[[:space:]].*//' | awk -v b=\$b '{print \$1 "\\t" b}' >> ${meta.id}_maxbin2.tsv
    done
    echo "MaxBin2 bins: \$(cut -f2 ${meta.id}_maxbin2.tsv | sort -u | grep -c . || true)"

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        maxbin2: \$(run_MaxBin.pl -v 2>&1 | grep -oE 'MaxBin [0-9.]+' | sed 's/MaxBin //')
    END_VERSIONS
    """

    stub:
    """
    printf 'NODE_1_length_3000_cov_10.0\\tmaxbin2.001\\n' > ${meta.id}_maxbin2.tsv
    touch ${meta.id}_maxbin2.log
    printf '"${task.process}":\\n    maxbin2: stub\\n' > versions.yml
    """
}
