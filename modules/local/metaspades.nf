process METASPADES {
    tag "${meta.id}"
    label 'process_high_memory'
    publishDir "${params.outdir}/assembly/metaspades", mode: params.publish_dir_mode, pattern: '*.{fa.gz,log}'

    conda 'bioconda::spades=4.3.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/bd/bd1aa46fe63e43f2a7bcd7cafded3236b4830bd8ec78adec0c9140e5330d908f/data'
        : 'community.wave.seqera.io/library/spades:4.3.0--ca99aa8b3ff910f5' }"
    // the checkpoint folder is outside the task folder: make it visible inside the container
    containerOptions { workflow.containerEngine == 'docker' ? "-v ${checkpoints}:${checkpoints}"
                     : (workflow.containerEngine in ['singularity', 'apptainer'] ? "-B ${checkpoints}" : '') }

    input:
    tuple val(meta), path(reads)
    val checkpoints   // folder for SPAdes working folders that outlive one attempt (a value: does not change the task hash)

    output:
    tuple val(meta), path("${meta.id}_contigs.fa"), emit: contigs
    path "${meta.id}_contigs.fa.gz"
    path "${meta.id}_spades.log"
    path 'versions.yml'                           , emit: versions

    script:
    // task.memory is null when the memory is asked for per node in clusterOptions instead of per CPU
    // (conf/truba.config: '--mem=120G'); fall back to that same figure. See lib/TrubaQueue.groovy memory().
    def memGb = task.memory ? task.memory.toGiga() : 120
    def mem = Math.max(1, (memGb * 0.95) as int)
    """
    # The SPAdes folder is kept outside the task folder, so an attempt stopped by a time limit (e.g. TRUBA debug, 4 h)
    # is continued by the next attempt from SPAdes' last checkpoint (--restart-from last) instead of starting over.
    ASM="${checkpoints}/${meta.id}"
    # what the folder was built from (read file names and sizes): a folder from other reads is never continued
    # The core count is part of the stamp: SPAdes allows -t to change on --restart-from, but an assembly finished
    # partly at one core count and partly at another is neither of the two, and cannot be reproduced. If the pin
    # changed since the stopped attempt, the checkpoint is dropped and the assembly starts again.
    STAMP=\$(ls -lL ${reads[0]} ${reads[1]} | awk '{print \$5, \$NF}')" cpus=${task.cpus}"
    if [ -d "\$ASM/pipeline_state" ] && [ "\$(cat "\$ASM/autoshotgun_input.txt" 2>/dev/null)" = "\$STAMP" ]; then
        echo "Continuing the assembly from its last checkpoint in \$ASM"
        metaspades.py --restart-from last -o "\$ASM" -t ${task.cpus} -m ${mem}
    else
        rm -rf "\$ASM" && mkdir -p "\$ASM"
        echo "\$STAMP" > "\$ASM/autoshotgun_input.txt"
        # --phred-offset 33: Illumina since 2011; auto-detection fails when qualities are uniform
        metaspades.py -1 ${reads[0]} -2 ${reads[1]} -o "\$ASM" -t ${task.cpus} -m ${mem} --phred-offset 33
    fi
    cp "\$ASM/contigs.fasta" ${meta.id}_contigs.fa
    gzip -c ${meta.id}_contigs.fa > ${meta.id}_contigs.fa.gz
    cp "\$ASM/spades.log" ${meta.id}_spades.log
    rm -rf "\$ASM"   # K*/ and tmp/ take many GB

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
