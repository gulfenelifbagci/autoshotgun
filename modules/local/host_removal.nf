// Map to the contaminant index (host genome, PhiX174, anything from --contaminant_fasta) and keep only
// pairs where BOTH reads are unmapped (SAM flags 4 and 8); a pair with one contaminant read is removed
// completely. One awk pass over the SAM stream does two things: it writes out the pairs that are kept,
// and it counts the primary alignments of each source, so PhiX and the host are reported separately
// without a second mapping pass.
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
    path phix_ids   // sequence names of the PhiX FASTA; an empty file when PhiX removal is off

    output:
    tuple val(meta), path("${meta.id}_clean_R{1,2}.fastq.gz"), emit: reads
    path "${meta.id}_host_removal.tsv"                       , emit: stats
    path 'versions.yml'                                      , emit: versions

    script:
    def st = Math.min(8, task.cpus as int)   // samtools threads; sort memory = threads x 2 GB
    """
    minimap2 -ax sr -t ${task.cpus} ${index} ${reads[0]} ${reads[1]} \\
        | awk -v idfile=${phix_ids} -v cf=counts.tsv '
            BEGIN { while ((getline l < idfile) > 0) if (l != "") phix[l] = 1 }
            /^@/ { print; next }
            {
                f = \$2 + 0
                unmapped   = int(f / 4)    % 2
                mate_unmap = int(f / 8)    % 2
                secondary  = int(f / 256)  % 2
                supp       = int(f / 2048) % 2
                # count every read once: primary alignments only
                if (!unmapped && !secondary && !supp) { if (\$3 in phix) ph++; else ho++ }
                # keep the pair only when neither read mapped to anything
                if (unmapped && mate_unmap && !secondary && !supp) print
            }
            END { printf "%d\\t%d\\n", ph + 0, ho + 0 > cf }' \\
        | samtools view -@ ${st} -b - \\
        | samtools sort -n -@ ${st} -m 2G -o unmapped.bam -
    samtools fastq -@ ${st} -n -1 ${meta.id}_clean_R1.fastq.gz -2 ${meta.id}_clean_R2.fastq.gz \\
        -0 /dev/null -s /dev/null unmapped.bam
    rm unmapped.bam

    n_in=\$(( \$(zcat ${reads[0]} | wc -l) / 4 ))
    n_out=\$(( \$(zcat ${meta.id}_clean_R1.fastq.gz | wc -l) / 4 ))
    read n_phix n_host < counts.tsv
    # pct_host keeps the meaning it has always had: the share of pairs that were removed
    awk -v s=${meta.id} -v i=\$n_in -v o=\$n_out -v p=\$n_phix -v h=\$n_host 'BEGIN {
        printf "sample\\tpairs_in\\tpairs_kept\\tpct_host\\tphix_reads\\thost_reads\\n%s\\t%d\\t%d\\t%.2f\\t%d\\t%d\\n",
               s, i, o, (i > 0 ? 100 * (i - o) / i : 0), p, h }' \\
        > ${meta.id}_host_removal.tsv
    cat ${meta.id}_host_removal.tsv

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
    printf 'sample\\tpairs_in\\tpairs_kept\\tpct_host\\tphix_reads\\thost_reads\\n${meta.id}\\t0\\t0\\t0\\t0\\t0\\n' > ${meta.id}_host_removal.tsv
    printf '"${task.process}":\\n    minimap2: stub\\n    samtools: stub\\n' > versions.yml
    """
}
