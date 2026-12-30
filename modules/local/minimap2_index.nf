// One minimap2 index of everything that has to leave the reads: the host genome, the PhiX174 control
// library, and anything given with --contaminant_fasta. One index means one mapping pass instead of
// one per contaminant; phix_ids.txt lets the removal step still count each source separately.
process MINIMAP2_INDEX {
    tag "${host_fasta.name == 'NO_FILE' ? 'contaminants' : host_fasta.name}"
    label 'process_medium'
    publishDir "${params.outdir}/host_index", mode: params.publish_dir_mode, pattern: '*.mmi'   // reuse with --host_fasta host.mmi

    conda 'bioconda::minimap2=2.30'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/40/40a39951375e148d401c77e200777053cb628a4095bda598f7d41db08cbbfa4c/data'
        : 'community.wave.seqera.io/library/minimap2:2.30--dde6b0c5fbc82ebd' }"

    input:
    path host_fasta    // assets/NO_FILE when there is no host genome
    path phix_fasta    // assets/NO_FILE with --skip_phix
    path extra_fasta   // assets/NO_FILE when --contaminant_fasta is not given

    output:
    path 'host.mmi'    , emit: index
    path 'phix_ids.txt', emit: phix_ids   // sequence names that came from the PhiX FASTA; empty file when PhiX is off
    path 'versions.yml', emit: versions

    script:
    """
    # one FASTA of every reference the reads have to be cleared of
    : > combined.fa
    for f in ${host_fasta} ${phix_fasta} ${extra_fasta}; do
        [ "\$f" = "NO_FILE" ] && continue
        case \$f in *.gz) zcat \$f >> combined.fa ;; *) cat \$f >> combined.fa ;; esac
    done
    test -s combined.fa || { echo "No contaminant sequences to index" >&2; exit 1; }

    # names minimap2 will report for PhiX contigs: the first word of each header
    : > phix_ids.txt
    if [ "${phix_fasta}" != "NO_FILE" ]; then
        grep '^>' ${phix_fasta} | sed 's/^>//' | awk '{print \$1}' > phix_ids.txt
    fi

    minimap2 -x sr -t ${task.cpus} -d host.mmi combined.fa
    rm combined.fa

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        minimap2: \$(minimap2 --version)
    END_VERSIONS
    """

    stub:
    """
    touch host.mmi
    touch phix_ids.txt
    printf '"${task.process}":\\n    minimap2: stub\\n' > versions.yml
    """
}
