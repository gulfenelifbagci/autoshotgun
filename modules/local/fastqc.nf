// FastQC at three stages: raw (after joining runs), trimmed (Trimmomatic), clean (host reads removed)
process FASTQC {
    tag "${meta.id}:${stage}"
    label 'process_low'
    publishDir path: { "${params.outdir}/qc/fastqc/${stage}" }, mode: params.publish_dir_mode, pattern: '*.html'

    // FastQC 0.12.1 (the nf-core image): 0.13.0 in its Seqera image (a very new Java) failed on real data while
    // writing the report icons ("image == null!", TRUBA, Dec 2026); the analysis itself is the same.
    conda 'bioconda::fastqc=0.12.1'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/fastqc:0.12.1--hdfd78af_0'
        : 'quay.io/biocontainers/fastqc:0.12.1--hdfd78af_0' }"

    input:
    tuple val(meta), path(reads, stageAs: 'input/*')
    val stage

    output:
    tuple val(meta), path('*.html'), emit: html
    tuple val(meta), path('*.zip') , emit: zip
    path 'versions.yml'            , emit: versions

    script:
    // uniform names: <sample>_R1 (raw), <sample>_trimmed_R1, <sample>_clean_R1
    def prefix = stage == 'raw' ? meta.id : "${meta.id}_${stage}"
    """
    # Java inside the container: plain C locale (TRUBA's Turkish locale is passed in by Singularity),
    # no display, and temporary files in the task folder rather than the node's /tmp
    export LC_ALL=C LANG=C
    export _JAVA_OPTIONS="-Djava.awt.headless=true -Djava.io.tmpdir=\$PWD/tmp"
    mkdir -p tmp
    ln -s ${reads[0]} ${prefix}_R1.fastq.gz
    ln -s ${reads[1]} ${prefix}_R2.fastq.gz
    fastqc --quiet --threads 2 --dir tmp ${prefix}_R1.fastq.gz ${prefix}_R2.fastq.gz

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        fastqc: \$(fastqc --version | sed 's/FastQC v//')
    END_VERSIONS
    """

    stub:
    def prefix = stage == 'raw' ? meta.id : "${meta.id}_${stage}"
    """
    touch ${prefix}_R1_fastqc.html ${prefix}_R2_fastqc.html ${prefix}_R1_fastqc.zip ${prefix}_R2_fastqc.zip
    printf '"${task.process}":\\n    fastqc: stub\\n' > versions.yml
    """
}
