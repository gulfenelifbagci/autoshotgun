// One table per output type for all samples; CPM and relative abundance; KEGG Orthology; stratified / unstratified.
process HUMANN_JOIN {
    label 'process_low'
    publishDir "${params.outdir}/read_based/humann/merged", mode: params.publish_dir_mode

    conda 'bioconda::humann=3.9 bioconda::metaphlan=4.1.1 conda-forge::glpk'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/humann:3.9--py312hdfd78af_2'
        : 'quay.io/biocontainers/humann:3.9--py312hdfd78af_2' }"

    input:
    path tables, stageAs: 'per_sample/*'
    path utility_db   // assets/NO_FILE = no KEGG Orthology tables

    output:
    path '*.tsv'       , emit: tables
    path 'split/*.tsv' , emit: split
    path 'versions.yml', emit: versions

    script:
    def ko = utility_db.name != 'NO_FILE'
    """
    for t in genefamilies pathabundance pathcoverage; do
        humann_join_tables -i per_sample -o \${t}.tsv --file_name \${t}
    done
    # sample names without HUMAnN's suffixes (_Abundance-RPKs, _Abundance, _Coverage)
    sed -i '1s/_Abundance-RPKs//g; 1s/_Abundance//g; 1s/_Coverage//g' genefamilies.tsv pathabundance.tsv pathcoverage.tsv

    # depth-independent units: CPM for statistics, relative abundance for plots
    humann_renorm_table -i genefamilies.tsv  -o genefamilies_cpm.tsv  --units cpm   --update-snames
    humann_renorm_table -i pathabundance.tsv -o pathabundance_cpm.tsv --units cpm   --update-snames
    humann_renorm_table -i pathabundance.tsv -o pathabundance_relab.tsv --units relab --update-snames

    if ${ko}; then
        humann_regroup_table -i genefamilies_cpm.tsv -c ${utility_db}/map_ko_uniref90.txt.gz -o ko_cpm.tsv
        humann_rename_table  -i ko_cpm.tsv -c ${utility_db}/map_ko_name.txt.gz -o ko_cpm_named.tsv
    fi

    mkdir split
    for f in genefamilies_cpm.tsv pathabundance_cpm.tsv pathabundance_relab.tsv ko_cpm_named.tsv; do
        if [ -s \$f ]; then humann_split_stratified_table -i \$f -o split; fi
    done

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        humann: \$(humann --version 2>&1 | grep -oE 'v[0-9]+([.][0-9]+)+' | head -1 | sed 's/v//')
    END_VERSIONS
    """

    stub:
    """
    mkdir split
    touch genefamilies.tsv pathabundance.tsv pathcoverage.tsv genefamilies_cpm.tsv pathabundance_cpm.tsv split/pathabundance_cpm_unstratified.tsv
    printf '"${task.process}":\\n    humann: stub\\n' > versions.yml
    """
}
