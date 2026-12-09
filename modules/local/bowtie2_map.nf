// Reads of one sample mapped to the contigs of one assembly (multi-sample coverage: every pair)
process BOWTIE2_MAP {
    tag "${asm.id}<-${rd.id}"
    label 'process_medium'
    publishDir path: { "${params.outdir}/binning/mapping/${asm.id}" }, mode: params.publish_dir_mode, pattern: '*.log'

    conda 'bioconda::bowtie2=2.5.5 bioconda::htslib=1.24 bioconda::samtools=1.24 conda-forge::pigz=2.8'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/70/7093a62c894ad3337cabda5efadce78a3ecdb5ba34cf8646743c6d43d8c4b77d/data'
        : 'community.wave.seqera.io/library/bowtie2_htslib_samtools_pigz:e1c7af09e1513a6c' }"

    input:
    tuple val(asm), path(index), val(rd), path(reads)

    output:
    tuple val(asm), path("${asm.id}__${rd.id}.bam"), path("${asm.id}__${rd.id}.bam.bai"), emit: bam
    path "${asm.id}__${rd.id}.bowtie2.log"                                              , emit: log
    path 'versions.yml'                                                                 , emit: versions

    script:
    def st = Math.min(8, task.cpus as int)
    """
    bowtie2 --sensitive --no-unal -p ${task.cpus} -x ${index}/${asm.id} -1 ${reads[0]} -2 ${reads[1]} \\
        2> ${asm.id}__${rd.id}.bowtie2.log \\
        | samtools sort -@ ${st} -m 2G -o ${asm.id}__${rd.id}.bam -
    samtools index ${asm.id}__${rd.id}.bam

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        bowtie2: \$(bowtie2 --version 2>&1 | head -1 | sed 's/^.*version //')
        samtools: \$(samtools --version | head -1 | sed 's/samtools //')
    END_VERSIONS
    """

    stub:
    """
    touch ${asm.id}__${rd.id}.bam ${asm.id}__${rd.id}.bam.bai ${asm.id}__${rd.id}.bowtie2.log
    printf '"${task.process}":\\n    bowtie2: stub\\n' > versions.yml
    """
}
