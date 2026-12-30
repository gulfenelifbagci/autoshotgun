// Marker-protein alignment (bac120) of the species representatives, for the tree.
// Needed because classify_wf skips the alignment for genomes it already placed by ANI.
process GTDBTK_ALIGN {
    label 'process_high'
    publishDir "${params.outdir}/mags/tree", mode: params.publish_dir_mode, pattern: '*.fasta.gz'

    conda 'bioconda::gtdbtk=2.8.0'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/gtdbtk:2.8.0--pyhdfd78af_0'
        : 'quay.io/biocontainers/gtdbtk:2.8.0--pyhdfd78af_0' }"

    input:
    path reps, stageAs: 'reps/*'
    path db

    output:
    path 'gtdbtk.bac120.user_msa.fasta.gz', emit: msa, optional: true
    path 'versions.yml'                   , emit: versions

    script:
    """
    export GTDBTK_DATA_PATH="\$(find -L ${db} -maxdepth 3 -name metadata -type d -exec dirname {} \\; | head -1)"
    gtdbtk identify --genome_dir reps -x fa --out_dir identify --cpus ${task.cpus}
    gtdbtk align --identify_dir identify --out_dir align --cpus ${task.cpus}
    f=\$(find align -name 'gtdbtk.bac120.user_msa.fasta*' | head -1)
    if [ -n "\$f" ]; then
        case \$f in *.gz) cp \$f gtdbtk.bac120.user_msa.fasta.gz ;; *) gzip -c \$f > gtdbtk.bac120.user_msa.fasta.gz ;; esac
    fi

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        gtdbtk: \$(gtdbtk --version 2>&1 | grep -oE 'version [0-9.]+' | head -1 | sed 's/version //')
        gtdbtk_db: \$(db_version.sh ${db})
    END_VERSIONS
    """

    stub:
    """
    for f in reps/*.fa; do printf '>%s\\nMKV\\n' "\$(basename \$f .fa)"; done | gzip > gtdbtk.bac120.user_msa.fasta.gz
    printf '"${task.process}":\\n    gtdbtk: stub\\n' > versions.yml
    """
}
