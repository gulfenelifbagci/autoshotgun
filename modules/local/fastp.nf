// Adapter and quality trimming. fastp finds the adapter of a paired-end library from the overlap of
// the two reads, so no adapter file is needed, and it trims the poly-G tails that two-colour
// chemistry (NovaSeq, NextSeq) writes at the end of short reads. Both are things Trimmomatic cannot do.
process FASTP {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/reads/fastp", mode: params.publish_dir_mode, pattern: '*.{json,html}'

    conda 'bioconda::fastp=1.4.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/77/779b25fffc4544e4d4e3bebf1c1a1f2fee9166515bfa15908b2fee95f513a402/data'
        : 'community.wave.seqera.io/library/fastp:1.4.0--df415eab5e33cb11' }"

    input:
    tuple val(meta), path(reads)
    path adapter_file   // assets/NO_FILE = let fastp find the adapter itself

    output:
    tuple val(meta), path("${meta.id}_trimmed_R{1,2}.fastq.gz"), emit: reads
    path "${meta.id}_fastp.json"                               , emit: json
    path "${meta.id}_fastp.html"                               , emit: html
    path 'versions.yml'                                        , emit: versions

    script:
    // fastp gains little above 16 threads (the compressor is the limit)
    def threads = Math.min(task.cpus as int, 16)
    // --detect_adapter_for_pe reads the adapter off the overlap; an explicit file wins when one is given
    def adapters = adapter_file.name == 'NO_FILE' ? '--detect_adapter_for_pe' : "--adapter_fasta ${adapter_file}"
    """
    fastp \\
        --in1 ${reads[0]} --in2 ${reads[1]} \\
        --out1 ${meta.id}_trimmed_R1.fastq.gz --out2 ${meta.id}_trimmed_R2.fastq.gz \\
        ${adapters} \\
        --qualified_quality_phred ${params.fastp_quality} \\
        --length_required ${params.fastp_min_len} \\
        --cut_right --cut_right_window_size ${params.fastp_cut_window} --cut_right_mean_quality ${params.fastp_cut_quality} \\
        --json ${meta.id}_fastp.json --html ${meta.id}_fastp.html \\
        --thread ${threads} \\
        2> ${meta.id}_fastp.log \\
        || { echo "fastp failed for ${meta.id}:" >&2; tail -20 ${meta.id}_fastp.log >&2; exit 1; }
    cat ${meta.id}_fastp.log

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        fastp: \$(fastp --version 2>&1 | sed 's/fastp //')
    END_VERSIONS
    """

    stub:
    """
    echo "" | gzip > ${meta.id}_trimmed_R1.fastq.gz
    echo "" | gzip > ${meta.id}_trimmed_R2.fastq.gz
    echo '{"summary": {}}' > ${meta.id}_fastp.json
    touch ${meta.id}_fastp.html
    printf '"${task.process}":\\n    fastp: stub\\n' > versions.yml
    """
}
