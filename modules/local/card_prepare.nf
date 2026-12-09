// CARD "protein homolog" models (genes that confer resistance by being present) as a DIAMOND database.
// Variant models need a specific mutation, which a homology search cannot judge, so they are not used.
process CARD_PREPARE {
    label 'process_low'

    conda 'bioconda::diamond=2.2.1'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/diamond:2.2.1--he361c42_0'
        : 'quay.io/biocontainers/diamond:2.2.1--he361c42_0' }"

    input:
    path card

    output:
    path 'CARD.dmnd'     , emit: dmnd
    path 'aro_index.tsv' , emit: aro
    path 'versions.yml'  , emit: versions

    script:
    """
    diamond makedb --in ${card}/protein_fasta_protein_homolog_model.fasta -d CARD --threads ${task.cpus}
    cp ${card}/aro_index.tsv aro_index.tsv

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        diamond: \$(diamond --version 2>&1 | sed 's/diamond version //')
        card: \$(grep -o '"_version": *"[^"]*"' ${card}/card.json 2>/dev/null | head -1 | sed 's/.*: *"//; s/"//' || echo unknown)
    END_VERSIONS
    """

    stub:
    """
    touch CARD.dmnd
    printf 'ARO Accession\\tCVTERM ID\\tModel Sequence ID\\tModel ID\\tModel Name\\tARO Name\\tProtein Accession\\tDNA Accession\\tAMR Gene Family\\tDrug Class\\tResistance Mechanism\\tCARD Short Name\\nARO:3000194\\t1\\t1\\t1\\ttetW\\ttet(W)\\tX\\tY\\ttetracycline-resistant ribosomal protection protein\\ttetracycline antibiotic\\tantibiotic target protection\\ttetW\\n' > aro_index.tsv
    printf '"${task.process}":\\n    diamond: stub\\n' > versions.yml
    """
}
