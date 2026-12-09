// Species clusters (average nucleotide identity >= 95 %); the best MAG of each cluster is its representative.
// CheckM2 values are passed in, so dRep does not run CheckM1.
process DREP {
    label 'process_high'
    publishDir "${params.outdir}/mags/drep", mode: params.publish_dir_mode

    conda 'bioconda::drep=4.0.3'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://depot.galaxyproject.org/singularity/drep:4.0.3--pyhdfd78af_0'
        : 'quay.io/biocontainers/drep:4.0.3--pyhdfd78af_0' }"

    input:
    path mags, stageAs: 'mags/*'
    path quality

    output:
    path 'representatives/*.fa', emit: representatives
    path 'Cdb.csv'             , emit: clusters
    path 'Wdb.csv'             , emit: winners
    path 'versions.yml'        , emit: versions

    script:
    """
    awk -F'\\t' -v OFS=',' 'NR == 1 {for (i = 1; i <= NF; i++) c[\$i] = i; print "genome", "completeness", "contamination"; next}
        {print \$c["MAG"] ".fa", \$c["Completeness"], \$c["Contamination"]}' ${quality} > genome_info.csv
    mkdir representatives
    n=\$(ls mags/*.fa | wc -l)
    if [ \$n -eq 1 ]; then
        # dRep needs at least 2 genomes: one MAG is its own species cluster
        g=\$(basename mags/*.fa)
        cp mags/\$g representatives/
        printf 'genome,secondary_cluster\\n%s,1_1\\n' "\$g" > Cdb.csv
        printf 'genome,cluster\\n%s,1_1\\n' "\$g" > Wdb.csv
    else
        dRep dereplicate drep -g mags/*.fa --genomeInfo genome_info.csv -sa ${params.drep_ani} \\
            -comp ${params.mq_completeness} -con ${params.mq_contamination} -p ${task.cpus}
        cp drep/dereplicated_genomes/*.fa representatives/
        cp drep/data_tables/Cdb.csv drep/data_tables/Wdb.csv .
    fi

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        drep: \$(dRep 2>&1 | grep -oE 'v[0-9.]+' | head -1 | sed 's/v//')
    END_VERSIONS
    """

    stub:
    """
    mkdir representatives; cp mags/*.fa representatives/
    printf 'genome,secondary_cluster\\n' > Cdb.csv; printf 'genome,cluster\\n' > Wdb.csv
    for f in mags/*.fa; do g=\$(basename \$f); printf '%s,1_1\\n' \$g >> Cdb.csv; printf '%s,1_1\\n' \$g >> Wdb.csv; done
    printf '"${task.process}":\\n    drep: stub\\n' > versions.yml
    """
}
