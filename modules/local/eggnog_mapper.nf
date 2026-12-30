// Functional annotation of all MAG proteins in one run (protein names are prefixed "MAG::", as in DBCAN).
// This is where KEGG comes from at the genome level: emapper writes KEGG_ko, KEGG_Pathway and KEGG_Module
// per protein, which HUMAnN cannot give because it profiles the whole community, not single genomes.
process EGGNOG_MAPPER {
    label 'process_high'
    publishDir "${params.outdir}/mags/eggnog", mode: params.publish_dir_mode

    conda 'bioconda::eggnog-mapper=2.1.15'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/eggnog-mapper:2.1.15--pyhdfd78af_1'
        : 'quay.io/biocontainers/eggnog-mapper:2.1.15--pyhdfd78af_1' }"

    input:
    path faa, stageAs: 'faa/*'
    path db

    output:
    path 'eggnog_annotations.tsv', emit: annotations
    path 'eggnog_mag_summary.tsv', emit: summary
    path 'versions.yml'          , emit: versions

    script:
    """
    for f in faa/*.faa; do
        m=\$(basename \$f .faa)
        awk -v m=\$m '/^>/ {split(substr(\$0, 2), a, " "); print ">" m "::" a[1]; next} {gsub(/\\*/, ""); print}' \$f
    done > all_proteins.faa

    # --itype proteins: genes are already called by Prodigal. --tax_scope auto keeps the orthologous group
    # at the narrowest level that still has an annotation.
    emapper.py \\
        -i all_proteins.faa \\
        --itype proteins \\
        -o eggnog \\
        --output_dir . \\
        --data_dir ${db} \\
        -m diamond \\
        --cpu ${task.cpus} \\
        --go_evidence non-electronic \\
        --tax_scope auto \\
        --temp_dir . \\
        --override
    cp eggnog.emapper.annotations eggnog_annotations.tsv

    eggnog_summary.py eggnog_annotations.tsv eggnog_mag_summary.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        eggnog-mapper: \$(emapper.py --version 2>&1 | grep -oE 'emapper-[0-9.]+' | head -1 | sed 's/emapper-//')
        eggnog_db: \$(cat ${db}/eggnog.db.version 2>/dev/null || basename \$(readlink -f ${db}))
    END_VERSIONS
    """

    stub:
    """
    printf '#query\\tseed_ortholog\\tevalue\\tscore\\teggNOG_OGs\\tmax_annot_lvl\\tCOG_category\\tDescription\\tPreferred_name\\tGOs\\tEC\\tKEGG_ko\\tKEGG_Pathway\\tKEGG_Module\\tKEGG_Reaction\\tKEGG_rclass\\tBRITE\\tKEGG_TC\\tCAZy\\tBiGG_Reaction\\tPFAMs\\n' > eggnog_annotations.tsv
    printf 'A.1::NODE_1_length_3000_cov_10.0_1\\t-\\t1e-50\\t100\\t-\\t-\\tC\\t-\\t-\\t-\\t-\\tko:K00001\\tko00010\\tM00001\\t-\\t-\\t-\\t-\\t-\\t-\\t-\\n' >> eggnog_annotations.tsv
    printf 'MAG\\tproteins_annotated\\tKO\\tKEGG_pathways\\tKEGG_modules\\tCAZy\\tCOG_categories\\n' > eggnog_mag_summary.tsv
    printf 'A.1\\t1\\t1\\t1\\t1\\t0\\t1\\n' >> eggnog_mag_summary.tsv
    printf '"${task.process}":\\n    eggnog-mapper: stub\\n    eggnog_db: stub\\n' > versions.yml
    """
}
