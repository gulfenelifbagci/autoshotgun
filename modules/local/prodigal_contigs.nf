// Genes on ALL contigs of one assembly (no length filter; -p meta: mixed community), for the contig-level ARG search.
// The contigs are split into one chunk per core and the chunks run side by side. This changes nothing in the
// result: with -p meta Prodigal does not train on the input, it scores every sequence against pre-computed
// profiles, so a contig's genes depend on that contig alone. (With -p single, as in PRODIGAL_MAGS, Prodigal
// does train on the input, which is why each MAG is given to it whole.)
process PRODIGAL_CONTIGS {
    tag "${meta.id}"
    label 'process_medium'

    conda 'bioconda::prodigal=2.6.3 conda-forge::pigz=2.6'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/10/1002f40f4e92c0ba2997f63be327489c8593ba96e6d470679d5857c467bd180d/data'
        : 'community.wave.seqera.io/library/prodigal_pigz:27b5cdb2d516f347' }"

    input:
    tuple val(meta), path(contigs)

    output:
    tuple val(meta), path("${meta.id}_proteins.faa"), emit: faa
    path 'versions.yml'                             , emit: versions

    script:
    def chunks = Math.max(1, task.cpus as int)
    """
    mkdir -p chunks
    # deal the contigs out over the chunks, one sequence at a time
    awk -v n=${chunks} 'BEGIN { c = 0 }
        /^>/ { c = c % n + 1 }
        { print > ("chunks/part_" c ".fa") }' ${contigs}

    one() {
        prodigal -i \$1 -a \$1.faa -o /dev/null -p meta -q
    }
    export -f one
    ls chunks/part_*.fa 2>/dev/null | xargs -P ${chunks} -I{} bash -c 'one {}'

    # join in chunk order, so the same contigs always come out in the same order
    : > ${meta.id}_proteins.faa
    for i in \$(seq 1 ${chunks}); do
        if [ -s chunks/part_\$i.fa.faa ]; then cat chunks/part_\$i.fa.faa >> ${meta.id}_proteins.faa; fi
    done
    rm -r chunks

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        prodigal: \$(prodigal -v 2>&1 | grep -oE 'V[0-9.]+' | sed 's/V//')
    END_VERSIONS
    """

    stub:
    """
    printf '>NODE_1_length_3000_cov_10.0_1 # 1 # 3 # 1\\nMKV\\n' > ${meta.id}_proteins.faa
    printf '"${task.process}":\\n    prodigal: stub\\n' > versions.yml
    """
}
