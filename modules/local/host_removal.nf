// Map to the host genome and keep only pairs where BOTH reads are unmapped (SAM flag 12);
// a pair with one host read is removed completely.
process HOST_REMOVAL {
    tag "${meta.id}"
    label 'process_high'
    publishDir "${params.outdir}/reads/host_removal", mode: params.publish_dir_mode, pattern: '*.tsv'

    conda 'bioconda::minimap2=2.30 bioconda::samtools=1.23.1'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/37/37671219cfd244eb9b33db9345d3543ffd83037419a1c57f4648aace493ec2c2/data'
        : 'community.wave.seqera.io/library/minimap2_samtools:b09096fc890429ce' }"

    input:
    tuple val(meta), path(reads)
    path index

    output:
    tuple val(meta), path("${meta.id}_clean_R{1,2}.fastq.gz"), emit: reads
    path "${meta.id}_host_removal.tsv"                       , emit: stats
    path 'versions.yml'                                      , emit: versions

    script:
    def st = Math.min(8, task.cpus as int)   // samtools threads; sort memory = threads x 2 GB
    """
    minimap2 -ax sr -t ${task.cpus} ${index} ${reads[0]} ${reads[1]} \\
        | samtools view -@ ${st} -b -f 12 -F 256 - \\
        | samtools sort -n -@ ${st} -m 2G -o unmapped.bam -
    samtools fastq -@ ${st} -n -1 ${meta.id}_clean_R1.fastq.gz -2 ${meta.id}_clean_R2.fastq.gz \\
        -0 /dev/null -s /dev/null unmapped.bam
    rm unmapped.bam

    n_in=\$(( \$(zcat ${reads[0]} | wc -l) / 4 ))
    n_out=\$(( \$(zcat ${meta.id}_clean_R1.fastq.gz | wc -l) / 4 ))
    awk -v s=${meta.id} -v i=\$n_in -v o=\$n_out 'BEGIN {
        printf "sample\\tpairs_in\\tpairs_kept\\tpct_host\\n%s\\t%d\\t%d\\t%.2f\\n", s, i, o, (i > 0 ? 100 * (i - o) / i : 0) }' \\
        > ${meta.id}_host_removal.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        minimap2: \$(minimap2 --version)
        samtools: \$(samtools --version | head -1 | sed 's/samtools //')
    END_VERSIONS
    """

    stub:
    """
    echo "" | gzip > ${meta.id}_clean_R1.fastq.gz
    echo "" | gzip > ${meta.id}_clean_R2.fastq.gz
    printf 'sample\\tpairs_in\\tpairs_kept\\tpct_host\\n${meta.id}\\t0\\t0\\t0\\n' > ${meta.id}_host_removal.tsv
    printf '"${task.process}":\\n    minimap2: stub\\n    samtools: stub\\n' > versions.yml
    """
}
