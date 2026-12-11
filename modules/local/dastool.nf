// DAS Tool: the best non-redundant bin set from MetaBAT2, MaxBin2 and CONCOCT, scored with single-copy genes.
// Output bins are named <sample>__<bin>.fa, so names stay unique across samples.
process DASTOOL {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/binning/dastool", mode: params.publish_dir_mode, pattern: '*.{tsv,log}'

    conda 'bioconda::das_tool=1.1.7'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/das_tool:1.1.7--r44hdfd78af_1'
        : 'quay.io/biocontainers/das_tool:1.1.7--r44hdfd78af_1' }"

    input:
    tuple val(meta), path(contigs), path(metabat2), path(maxbin2), path(concoct)

    output:
    tuple val(meta), path('bins/*.fa'), emit: bins, optional: true
    path "${meta.id}_dastool_summary.tsv", emit: summary
    path "${meta.id}_dastool.log"        , emit: log
    path 'versions.yml'                  , emit: versions

    script:
    """
    # a binner with 0 bins gives an empty table, which DAS Tool cannot read: leave it out
    inputs=""; labels=""
    for t in metabat2 maxbin2 concoct; do
        f=${meta.id}_\${t}.tsv
        if [ -s \$f ]; then inputs="\${inputs:+\$inputs,}\$f"; labels="\${labels:+\$labels,}\$t"; fi
    done
    mkdir bins
    if [ -z "\$inputs" ]; then
        echo "No binner produced bins for ${meta.id}: 0 DAS Tool bins" | tee ${meta.id}_dastool.log
    else
        set +e
        DAS_Tool -i \$inputs -l \$labels -c ${contigs} -o das/${meta.id} --search_engine diamond \\
            --score_threshold ${params.dastool_score} --write_bins -t ${task.cpus} > ${meta.id}_dastool.log 2>&1
        status=\$?
        set -e
        n=\$( (ls das/${meta.id}_DASTool_bins/*.fa 2>/dev/null || true) | wc -l)   # '|| true': with pipefail, no bins would stop the script here
        if [ \$n -eq 0 ]; then
            if grep -qi "no bins with bin-score" ${meta.id}_dastool.log das/*.log 2>/dev/null; then
                echo "No bin reached score ${params.dastool_score} for ${meta.id}: 0 bins (a result, not an error)"
            else
                echo "DAS Tool failed for ${meta.id} (exit \$status):" >&2; tail -20 ${meta.id}_dastool.log >&2; exit 1
            fi
        fi
        for f in das/${meta.id}_DASTool_bins/*.fa; do
            [ -e "\$f" ] || continue
            cp \$f bins/${meta.id}__\$(basename \$f)
        done
    fi
    if [ -s das/${meta.id}_DASTool_summary.tsv ]; then
        awk -F'\\t' -v s=${meta.id} -v OFS='\\t' 'NR == 1 {print "sample", \$0; next} {\$1 = s "__" \$1; print s, \$0}' \\
            das/${meta.id}_DASTool_summary.tsv > ${meta.id}_dastool_summary.tsv
    else
        printf 'sample\\tbin\\n' > ${meta.id}_dastool_summary.tsv
    fi
    echo "DAS Tool bins: \$( (ls bins/*.fa 2>/dev/null || true) | wc -l)"

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        das_tool: \$(DAS_Tool --version 2>&1 | grep -oE '[0-9]+\\.[0-9]+\\.[0-9]+' | head -1)
    END_VERSIONS
    """

    stub:
    """
    mkdir bins; printf '>NODE_1_length_3000_cov_10.0\\nACGT\\n' > bins/${meta.id}__metabat2.1.fa
    printf 'sample\\tbin\\n' > ${meta.id}_dastool_summary.tsv
    touch ${meta.id}_dastool.log
    printf '"${task.process}":\\n    das_tool: stub\\n' > versions.yml
    """
}
