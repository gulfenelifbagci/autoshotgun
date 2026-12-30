// Assembly per sample with MEGAHIT (--assembler megahit). Much faster and much lighter on memory than
// metaSPAdes, at the cost of shorter contigs; useful for many samples, for a first look, or when a
// sample is too large for the memory a queue will give. Contig names are rewritten to the SPAdes
// "NODE_i_length_L_cov_C" form, because the summary reads the contig length out of the name.
process MEGAHIT {
    tag "${meta.id}"
    label 'process_high'
    publishDir "${params.outdir}/assembly/megahit", mode: params.publish_dir_mode, pattern: '*.{gz,log}'

    conda 'bioconda::megahit=1.2.9 conda-forge::pigz=2.6'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/f2/f2cb827988dca7067ff8096c37cb20bc841c878013da52ad47a50865d54efe83/data'
        : 'community.wave.seqera.io/library/megahit_pigz:87a590163e594224' }"

    input:
    tuple val(meta), path(reads)

    output:
    tuple val(meta), path("${meta.id}_contigs.fa"), emit: contigs
    path "${meta.id}_contigs.fa.gz"
    path "${meta.id}_megahit.log"
    path 'versions.yml'                           , emit: versions

    script:
    // task.memory is null when the memory is asked for per node in clusterOptions instead of per CPU
    // (conf/truba.config: '--mem=120G'); fall back to that same figure. See lib/TrubaQueue.groovy memory().
    def memGb = task.memory ? task.memory.toGiga() : 120
    def mem = Math.max(1, (memGb * 0.9) as int)
    """
    megahit -1 ${reads[0]} -2 ${reads[1]} -o out -t ${task.cpus} -m \$(( ${mem} * 1000000000 )) --min-contig-len 200

    # >k141_7 flag=1 multi=12.3456 len=3000  ->  >NODE_1_length_3000_cov_12.3456
    awk 'BEGIN { i = 0 }
        /^>/ { i++
               cov = "0.0000"; len = 0
               for (j = 1; j <= NF; j++) {
                   if (\$j ~ /^multi=/) { cov = substr(\$j, 7) }
                   if (\$j ~ /^len=/)   { len = substr(\$j, 5) }
               }
               print ">NODE_" i "_length_" len "_cov_" cov; next }
        { print }' out/final.contigs.fa > ${meta.id}_contigs.fa

    gzip -c ${meta.id}_contigs.fa > ${meta.id}_contigs.fa.gz
    cp out/log ${meta.id}_megahit.log
    rm -rf out

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        megahit: \$(megahit --version 2>&1 | sed 's/MEGAHIT v//')
    END_VERSIONS
    """

    stub:
    """
    printf '>NODE_1_length_3000_cov_10.0000\\nACGT\\n' > ${meta.id}_contigs.fa
    gzip -c ${meta.id}_contigs.fa > ${meta.id}_contigs.fa.gz
    touch ${meta.id}_megahit.log
    printf '"${task.process}":\\n    megahit: stub\\n' > versions.yml
    """
}
