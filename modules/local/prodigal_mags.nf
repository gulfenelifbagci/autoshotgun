// Genes of every MAG (-p single: each MAG is one genome, Prodigal trains on it). Several MAGs in parallel.
process PRODIGAL_MAGS {
    label 'process_medium'
    publishDir "${params.outdir}/mags/genes", mode: params.publish_dir_mode

    conda 'bioconda::prodigal=2.6.3 conda-forge::pigz=2.6'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/10/1002f40f4e92c0ba2997f63be327489c8593ba96e6d470679d5857c467bd180d/data'
        : 'community.wave.seqera.io/library/prodigal_pigz:27b5cdb2d516f347' }"

    input:
    path mags, stageAs: 'mags/*'

    output:
    path '*.faa'       , emit: faa
    path '*.gff'       , emit: gff
    path 'versions.yml', emit: versions

    script:
    """
    one() {
        m=\$(basename \$1 .fa)
        prodigal -i \$1 -a \$m.faa.tmp -f gff -o \$m.gff -p single -q
        sed 's/\\*\$//' \$m.faa.tmp > \$m.faa && rm \$m.faa.tmp   # drop the stop-codon '*'
    }
    export -f one
    ls mags/*.fa | xargs -P ${task.cpus} -I{} bash -c 'one {}'

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        prodigal: \$(prodigal -v 2>&1 | grep -oE 'V[0-9.]+' | sed 's/V//')
    END_VERSIONS
    """

    stub:
    """
    for f in mags/*.fa; do m=\$(basename \$f .fa); printf '>c_1\\nMKV\\n' > \$m.faa; touch \$m.gff; done
    printf '"${task.process}":\\n    prodigal: stub\\n' > versions.yml
    """
}
