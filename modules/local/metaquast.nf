// Reference-free assembly statistics for all samples in one report (one column per sample)
process METAQUAST {
    label 'process_medium'
    publishDir "${params.outdir}/assembly", mode: params.publish_dir_mode

    conda 'conda-forge::python=3.11 bioconda::quast=5.3.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/a5/a515d04307ea3e0178af75132105cd36c87d0116c6f9daecf81650b973e870fd/data'
        : 'community.wave.seqera.io/library/quast:5.3.0--755a216045b6dbdd' }"

    input:
    tuple val(ids), path(contigs, stageAs: 'contigs/*')

    output:
    path 'metaquast'          , emit: dir
    path 'metaquast/report.tsv', emit: report
    path 'versions.yml'       , emit: versions

    script:
    // -m 500: only contigs >= 500 bp are counted; --max-ref-number 0: no reference download
    """
    metaquast.py ${contigs.join(' ')} --labels ${ids.join(',')} -o metaquast -m 500 --threads ${task.cpus} --max-ref-number 0
    # without references metaQUAST writes the combined report in a subfolder on some versions
    if [ ! -s metaquast/report.tsv ]; then
        f=\$(find metaquast -name report.tsv | head -1); cp "\$f" metaquast/report.tsv
    fi

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        quast: \$(metaquast.py --version 2>&1 | grep -oE '[0-9]+\\.[0-9]+\\.[0-9]+' | head -1)
    END_VERSIONS
    """

    stub:
    """
    mkdir metaquast; printf 'Assembly\\t${ids.join('\\t')}\\n' > metaquast/report.tsv
    printf '"${task.process}":\\n    quast: stub\\n' > versions.yml
    """
}
