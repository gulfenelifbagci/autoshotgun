process CONCOCT {
    tag "${meta.id}"
    label 'process_medium'
    publishDir "${params.outdir}/binning/concoct", mode: params.publish_dir_mode, pattern: '*.{tsv,log}'

    conda 'bioconda::concoct=1.1.0 conda-forge::setuptools=70'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/b4/b414706a0ce09cd26055f920ea4d7db8e6e0a4845f806f0918e9792a2c847f95/data'
        : 'community.wave.seqera.io/library/concoct_setuptools:7d62fa8e6704b1fe' }"

    input:
    tuple val(meta), path(contigs), path(bams), path(bais)

    output:
    tuple val(meta), path("${meta.id}_concoct.tsv"), emit: contig2bin
    path "${meta.id}_concoct.log"                  , emit: log
    path 'versions.yml'                            , emit: versions

    script:
    def bamlist = (bams instanceof List ? bams : [bams]).sort { b -> b.name }.join(' ')
    """
    export OMP_NUM_THREADS=${task.cpus}
    {
        # 1. cut contigs into 10 kb pieces, so long contigs do not dominate
        cut_up_fasta.py ${contigs} -c ${params.concoct_chunk} -o 0 --merge_last -b pieces.bed > pieces.fa
        # 2. coverage of each piece in each sample's BAM
        concoct_coverage_table.py pieces.bed ${bamlist} > coverage_table.tsv
        # 3. cluster the pieces (fixed seed: reproducible bins)
        concoct --composition_file pieces.fa --coverage_file coverage_table.tsv -b out/ -t ${task.cpus} -s ${params.seed}
        # 4. each original contig gets the bin of most of its pieces
        merge_cutup_clustering.py out/clustering_gt1000.csv > clustering_merged.csv
    } > ${meta.id}_concoct.log 2>&1
    tail -n +2 clustering_merged.csv | awk -F',' '{print \$1 "\\tconcoct." \$2}' > ${meta.id}_concoct.tsv
    echo "CONCOCT bins: \$(cut -f2 ${meta.id}_concoct.tsv | sort -u | grep -c . || true)"

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        concoct: \$(concoct --version 2>&1 | sed 's/concoct //')
    END_VERSIONS
    """

    stub:
    """
    printf 'NODE_1_length_3000_cov_10.0\\tconcoct.0\\n' > ${meta.id}_concoct.tsv
    touch ${meta.id}_concoct.log
    printf '"${task.process}":\\n    concoct: stub\\n' > versions.yml
    """
}
