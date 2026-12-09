process TRIMMOMATIC {
    tag "${meta.id}"
    label 'process_low'
    publishDir "${params.outdir}/reads/trimmomatic", mode: params.publish_dir_mode, pattern: '*.log'

    conda 'bioconda::trimmomatic=0.39'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/2a/2aac61eceef146ec8b1c0bb117542dfffb0dce0b720efb867c69a71ee4774f57/data'
        : 'community.wave.seqera.io/library/trimmomatic:0.39--1ffbebb3556a75f8' }"

    input:
    tuple val(meta), path(reads)
    path adapter_file   // assets/NO_FILE = use params.adapters from Trimmomatic's own adapter folder

    output:
    tuple val(meta), path("${meta.id}_trimmed_R{1,2}.fastq.gz"), emit: reads
    path "${meta.id}_trimmomatic.log"                          , emit: log
    path 'versions.yml'                                        , emit: versions

    script:
    def adapters = adapter_file.name == 'NO_FILE'
        ? "\$(dirname \$(readlink -f \$(command -v trimmomatic)))/adapters/${params.adapters}"
        : "${adapter_file}"
    // Trimmomatic gains little beyond ~16 threads; Java needs an explicit heap size
    def threads = Math.min(task.cpus as int, 16)
    def heap = Math.max(1, (task.memory.toGiga() * 0.8) as int)
    """
    ADAPTERS="${adapters}"
    test -s "\$ADAPTERS" || { echo "Adapter file not found: \$ADAPTERS" >&2; exit 1; }
    export _JAVA_OPTIONS="-Xmx${heap}g"

    # -phred33: all Illumina data since 2011 (CASAVA 1.8); auto-detection fails when qualities are uniform
    trimmomatic PE -threads ${threads} -phred33 \\
        ${reads[0]} ${reads[1]} \\
        ${meta.id}_trimmed_R1.fastq.gz ${meta.id}_unpaired_R1.fastq.gz \\
        ${meta.id}_trimmed_R2.fastq.gz ${meta.id}_unpaired_R2.fastq.gz \\
        ILLUMINACLIP:\$ADAPTERS:${params.trim_illuminaclip} \\
        LEADING:${params.trim_leading} TRAILING:${params.trim_trailing} \\
        SLIDINGWINDOW:${params.trim_slidingwindow} MINLEN:${params.trim_minlen} \\
        2> ${meta.id}_trimmomatic.log \\
        || { echo "Trimmomatic failed for ${meta.id}:" >&2; tail -20 ${meta.id}_trimmomatic.log >&2; exit 1; }
    rm -f ${meta.id}_unpaired_R?.fastq.gz   # pairs whose partner was dropped are not used
    cat ${meta.id}_trimmomatic.log

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        trimmomatic: \$(trimmomatic -version 2>/dev/null | grep -v Picked)
    END_VERSIONS
    """

    stub:
    """
    echo "" | gzip > ${meta.id}_trimmed_R1.fastq.gz
    echo "" | gzip > ${meta.id}_trimmed_R2.fastq.gz
    touch ${meta.id}_trimmomatic.log
    printf '"${task.process}":\\n    trimmomatic: stub\\n' > versions.yml
    """
}
