// One read pair per sample: checks MD5 sums (if given), joins the sample's runs in samplesheet order,
// and checks that R1 and R2 have the same number of reads.
process PREPARE_READS {
    tag "${meta.id}"
    label 'process_low'
    publishDir "${params.outdir}/reads/prepare", mode: params.publish_dir_mode, pattern: '*.tsv'

    conda 'bioconda::seqkit=2.13.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/29/297e985dd395d87f9089b314dbe685ddce59fa0770c4d1f5e1009bc7b6ec7a8d/data'
        : 'community.wave.seqera.io/library/seqkit:2.13.0--3bacfb68370dd835' }"

    input:
    tuple val(meta), path(r1, arity: '1..*', stageAs: 'in/r1_??/*'), path(r2, arity: '1..*', stageAs: 'in/r2_??/*')

    output:
    tuple val(meta), path("${meta.id}_R{1,2}.fastq.gz"), emit: reads
    path "${meta.id}_reads.tsv"                         , emit: stats
    path 'versions.yml'                                 , emit: versions

    script:
    def r1s = r1 as List
    def r2s = r2 as List
    def md5 = []
    meta.runs.eachWithIndex { _run, i ->
        if (meta.md5_1[i]) md5 << "${meta.md5_1[i]}  ${r1s[i]}"
        if (meta.md5_2[i]) md5 << "${meta.md5_2[i]}  ${r2s[i]}"
    }
    """
    # 1. MD5 check (only for files with an md5 in the samplesheet)
    if [ ${md5.size()} -gt 0 ]; then
        printf '%s\\n' ${md5.collect { m -> "'${m}'" }.join(' ')} > md5_expected.txt
        md5sum -c md5_expected.txt
    fi

    # 2. Join runs (gzip-compressed or plain FASTQ); one run is linked, not copied
    join_runs() {
        out=\$1; shift
        if [ \$# -eq 1 ] && [[ \$1 == *.gz ]]; then ln -s "\$1" "\$out"; return; fi
        for f in "\$@"; do
            if [[ \$f == *.gz ]]; then cat "\$f"; else gzip -c "\$f"; fi
        done > "\$out"
    }
    join_runs ${meta.id}_R1.fastq.gz ${r1s.join(' ')}
    join_runs ${meta.id}_R2.fastq.gz ${r2s.join(' ')}

    # 3. Read counts: R1 and R2 must match
    seqkit stats -T -j ${task.cpus} ${meta.id}_R1.fastq.gz ${meta.id}_R2.fastq.gz > stats.tsv
    n1=\$(awk -F'\\t' 'NR==2 {print \$4}' stats.tsv)
    n2=\$(awk -F'\\t' 'NR==3 {print \$4}' stats.tsv)
    if [ "\$n1" != "\$n2" ]; then
        echo "ERROR: ${meta.id}: R1 has \$n1 reads but R2 has \$n2. A run is incomplete or R1/R2 are swapped." >&2
        exit 1
    fi
    printf 'sample\\truns\\tread_pairs\\tmd5_checked\\n${meta.id}\\t${meta.runs.join(',')}\\t%s\\t%s\\n' "\$n1" "${md5.size()}" > ${meta.id}_reads.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        seqkit: \$(seqkit version | sed 's/seqkit v//')
    END_VERSIONS
    """

    stub:
    """
    echo "" | gzip > ${meta.id}_R1.fastq.gz
    echo "" | gzip > ${meta.id}_R2.fastq.gz
    printf 'sample\\truns\\tread_pairs\\tmd5_checked\\n${meta.id}\\t${meta.runs.join(',')}\\t0\\t0\\n' > ${meta.id}_reads.tsv
    printf '"${task.process}":\\n    seqkit: stub\\n' > versions.yml
    """
}
