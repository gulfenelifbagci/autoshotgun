process METASPADES {
    tag "${meta.id}"
    label 'process_high_memory'
    publishDir "${params.outdir}/assembly/metaspades", mode: params.publish_dir_mode, pattern: '*.{fa.gz,log}'

    conda 'bioconda::spades=4.3.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/bd/bd1aa46fe63e43f2a7bcd7cafded3236b4830bd8ec78adec0c9140e5330d908f/data'
        : 'community.wave.seqera.io/library/spades:4.3.0--ca99aa8b3ff910f5' }"

    input:
    tuple val(meta), path(reads)

    output:
    tuple val(meta), path("${meta.id}_contigs.fa"), emit: contigs
    path "${meta.id}_contigs.fa.gz"               , emit: contigs_gz
    path "${meta.id}_spades.log"                  , emit: log
    path 'versions.yml'                           , emit: versions

    script:
    def mem = Math.max(1, (task.memory.toGiga() * 0.95) as int)
    """
    # --phred-offset 33: Illumina since 2011; auto-detection fails when qualities are uniform
    metaspades.py -1 ${reads[0]} -2 ${reads[1]} -o asm -t ${task.cpus} -m ${mem} --phred-offset 33
    cp asm/contigs.fasta ${meta.id}_contigs.fa
    gzip -c ${meta.id}_contigs.fa > ${meta.id}_contigs.fa.gz
    cp asm/spades.log ${meta.id}_spades.log
    rm -rf asm   # K*/ and tmp/ take many GB

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        spades: \$(metaspades.py --version 2>&1 | sed 's/^.*SPAdes genome assembler v//; s/ .*//')
    END_VERSIONS
    """

    stub:
    """
    printf '>NODE_1_length_3000_cov_10.0\\nACGT\\n' > ${meta.id}_contigs.fa
    gzip -c ${meta.id}_contigs.fa > ${meta.id}_contigs.fa.gz
    touch ${meta.id}_spades.log
    printf '"${task.process}":\\n    spades: stub\\n' > versions.yml
    """
}
