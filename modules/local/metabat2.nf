process METABAT2 {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/binning/metabat2", mode: params.publish_dir_mode, pattern: '*.{tsv,log}'

    conda 'bioconda::metabat2=2.17'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/metabat2:2.17--hd498684_0'
        : 'quay.io/biocontainers/metabat2:2.17--hd498684_0' }"

    input:
    tuple val(meta), path(contigs), path(depth)

    output:
    tuple val(meta), path("${meta.id}_metabat2.tsv"), emit: contig2bin   // contig <tab> bin (may be empty)
    path "${meta.id}_metabat2.log"                  , emit: log
    path 'versions.yml'                             , emit: versions

    script:
    // no --unbinned: the leftover contigs would otherwise be read as a bin by DAS Tool
    """
    mkdir bins
    set +e
    metabat2 -i ${contigs} -a ${depth} -o bins/metabat2 -m ${params.metabat_min_contig} -t ${task.cpus} --seed ${params.seed} > ${meta.id}_metabat2.log 2>&1
    status=\$?
    set -e
    if [ \$status -ne 0 ]; then
        if grep -q "no large target contigs" ${meta.id}_metabat2.log; then
            echo "No contigs >= ${params.metabat_min_contig} bp: 0 bins (a result, not an error)"
        else
            tail -20 ${meta.id}_metabat2.log >&2; exit \$status
        fi
    fi
    : > ${meta.id}_metabat2.tsv
    for f in bins/*.fa; do
        [ -e "\$f" ] || continue
        b=\$(basename \$f .fa)
        grep '^>' \$f | sed 's/^>//; s/[[:space:]].*//' | awk -v b=\$b '{print \$1 "\\t" b}' >> ${meta.id}_metabat2.tsv
    done
    echo "MetaBAT2 bins: \$(cut -f2 ${meta.id}_metabat2.tsv | sort -u | grep -c . || true)"

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        metabat2: \$(metabat2 --help 2>&1 | grep -oE 'version [0-9.]+' | head -1 | sed 's/version //')
    END_VERSIONS
    """

    stub:
    """
    printf 'NODE_1_length_3000_cov_10.0\\tmetabat2.1\\n' > ${meta.id}_metabat2.tsv
    touch ${meta.id}_metabat2.log
    printf '"${task.process}":\\n    metabat2: stub\\n' > versions.yml
    """
}
