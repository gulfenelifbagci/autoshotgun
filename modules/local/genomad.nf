// Plasmids and viruses (incl. proviruses) among ALL contigs of one assembly: plasmids are rarely binned into MAGs,
// so this is run on the assembly, and the results are joined with the contig-level ARG hits.
process GENOMAD {
    tag "${meta.id}"
    label 'process_high'
    publishDir "${params.outdir}/mobile_elements/genomad", mode: params.publish_dir_mode

    conda 'bioconda::genomad=1.13.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/6f/6f85f5f1506356a6be2ffb05c05d9297f2be0e2253c4e769f4d95a1552ef1880/data'
        : 'community.wave.seqera.io/library/genomad:1.13.0--82a58f1eca0eabc7' }"

    input:
    tuple val(meta), path(contigs)
    path db

    output:
    path "${meta.id}_plasmid_summary.tsv", emit: plasmid
    path "${meta.id}_virus_summary.tsv"  , emit: virus
    path 'versions.yml'                  , emit: versions

    script:
    // --genomad_min_len 0 (the default) gives geNomad every contig. geNomad already guards itself on short
    // sequences: below 2.5 kb it demands a virus hallmark gene before it calls one. Raising the cut-off only
    // saves time, and it costs the plasmid/virus call of exactly the short contigs most ARGs sit on.
    def min_len = (params.genomad_min_len ?: 0) as int
    def select = min_len > 0
        ? "awk -v m=${min_len} 'BEGIN {RS = \">\"; ORS = \"\"} NR > 1 { n = split(\$0, l, \"\\n\"); s = \"\"; for (i = 2; i <= n; i++) s = s l[i]; if (length(s) >= m) print \">\" \$0 }' ${contigs} > ${meta.id}.fna"
        : "ln -s ${contigs} ${meta.id}.fna"
    """
    ${select}
    genomad end-to-end --cleanup --splits 8 --threads ${task.cpus} ${meta.id}.fna out ${db}
    cp out/${meta.id}_summary/${meta.id}_plasmid_summary.tsv ${meta.id}_plasmid_summary.tsv
    cp out/${meta.id}_summary/${meta.id}_virus_summary.tsv ${meta.id}_virus_summary.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        genomad: \$(genomad --version 2>&1 | grep -oE '[0-9]+\\.[0-9]+\\.[0-9]+' | head -1)
        genomad_db: \$(db_version.sh ${db})
    END_VERSIONS
    """

    stub:
    """
    printf 'seq_name\\tlength\\ttopology\\tn_genes\\tgenetic_code\\tplasmid_score\\tfdr\\tn_hallmarks\\tmarker_enrichment\\tconjugation_genes\\tamr_genes\\nNODE_1_length_3000_cov_10.0\\t3000\\tNo terminal repeats\\t3\\t11\\t0.95\\tNA\\t1\\t5\\tNA\\tNA\\n' > ${meta.id}_plasmid_summary.tsv
    printf 'seq_name\\tlength\\ttopology\\tcoordinates\\tn_genes\\tgenetic_code\\tvirus_score\\tfdr\\tn_hallmarks\\tmarker_enrichment\\ttaxonomy\\n' > ${meta.id}_virus_summary.tsv
    printf '"${task.process}":\\n    genomad: stub\\n' > versions.yml
    """
}
