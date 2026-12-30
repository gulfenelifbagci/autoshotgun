// Resistance (AMR), stress and virulence genes in every MAG: proteins + DNA + gene positions ("combined" mode).
// --organism (from the GTDB species) adds the point mutations NCBI curates for that species.
process AMRFINDER {
    label 'process_medium'
    publishDir "${params.outdir}/mags/amrfinderplus", mode: params.publish_dir_mode

    conda 'bioconda::ncbi-amrfinderplus=4.2.7'
    container "${ workflow.containerEngine in ['singularity', 'apptainer']
        ? 'https://community-cr-prod.seqera.io/docker/registry/v2/blobs/sha256/00/00cad0bb4c7cb85b0906f357e5197bcabb32569f9b48ff049f081b5bafd04aca/data'
        : 'community.wave.seqera.io/library/ncbi-amrfinderplus:4.2.7--01f7d2a8fad0d3aa' }"

    input:
    path mags, stageAs: 'mags/*'
    path faa , stageAs: 'faa/*'
    path gff , stageAs: 'gff/*'
    path gtdb, stageAs: 'gtdb/*'   // GTDB-Tk summaries, or assets/NO_FILE
    path db

    output:
    path '*.amrfinder.tsv', emit: tsv
    path 'versions.yml'   , emit: versions

    script:
    """
    organism() {   # GTDB species -> AMRFinderPlus --organism (only species with curated point mutations)
        tax=\$(cat gtdb/*.summary.tsv 2>/dev/null | awk -F'\\t' -v m="\$1" '\$1 == m {print \$2}')
        case "\$tax" in
            *"s__Escherichia coli"*)                                     echo Escherichia ;;
            *"g__Salmonella;"*)                                          echo Salmonella ;;
            *"s__Klebsiella pneumoniae"*)                                echo Klebsiella_pneumoniae ;;
            *"s__Enterococcus faecalis"*)                                echo Enterococcus_faecalis ;;
            *"s__Enterococcus_B faecium"*|*"s__Enterococcus faecium"*)   echo Enterococcus_faecium ;;
            *"s__Clostridioides difficile"*)                             echo Clostridioides_difficile ;;
            *"g__Campylobacter"*)                                        echo Campylobacter ;;
            *"s__Staphylococcus aureus"*)                                echo Staphylococcus_aureus ;;
            *"s__Pseudomonas aeruginosa"*)                               echo Pseudomonas_aeruginosa ;;
            *"s__Acinetobacter baumannii"*)                              echo Acinetobacter_baumannii ;;
        esac
    }
    one() {
        m=\$(basename \$1 .fa)
        org=\$(organism \$m); opt=""; [ -n "\$org" ] && opt="--organism \$org"
        amrfinder --database ${db} -p faa/\$m.faa -n \$1 -g gff/\$m.gff --annotation_format prodigal \\
            --plus \$opt --name \$m --threads 4 -o \$m.amrfinder.tmp > \$m.amrfinder.log 2>&1 \\
            && mv \$m.amrfinder.tmp \$m.amrfinder.tsv || { echo "AMRFinderPlus failed for \$m:"; tail -5 \$m.amrfinder.log; return 1; }
    }
    export -f organism one
    ls mags/*.fa | xargs -P \$(( ${task.cpus} / 4 > 0 ? ${task.cpus} / 4 : 1 )) -I{} bash -c 'one {}'

    cat <<END_VERSIONS > versions.yml
    "${task.process}":
        amrfinderplus: \$(amrfinder --version 2>/dev/null | tail -1)
        amrfinderplus_database: \$(amrfinder --database ${db} --database_version 2>&1 | grep -i 'database version' | sed 's/.*: //')
        amrfinder_db: \$(db_version.sh ${db})
    END_VERSIONS
    """

    stub:
    """
    for f in mags/*.fa; do m=\$(basename \$f .fa)
        printf 'Name\\tProtein id\\tContig id\\tStart\\tStop\\tStrand\\tElement symbol\\tElement name\\tScope\\tType\\tSubtype\\tClass\\tSubclass\\tMethod\\n' > \$m.amrfinder.tsv
        printf '%s\\tc_1\\tc\\t1\\t3\\t+\\ttet(W)\\ttetracycline resistance\\tcore\\tAMR\\tAMR\\tTETRACYCLINE\\tTETRACYCLINE\\tBLASTX\\n' \$m >> \$m.amrfinder.tsv
    done
    printf '"${task.process}":\\n    amrfinderplus: stub\\n' > versions.yml
    """
}
