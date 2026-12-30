#!/usr/bin/env nextflow
/*
 * autoshotgun: one fixed shotgun metagenomics workflow, raw paired-end FASTQ to MAGs, abundance and resistance genes
 *
 * This file is the entry point only. It reads the samplesheet, prints the step plan and starts the workflow.
 *
 *   workflows/autoshotgun.nf                  the whole pipeline: calls the subworkflows below in order
 *   subworkflows/local/read_preparation.nf    join runs, FastQC, Trimmomatic, host removal
 *   subworkflows/local/read_profiling.nf      MetaPhlAn 4, HUMAnN 3
 *   subworkflows/local/assembly.nf            metaSPAdes, metaQUAST, contigs >= 2 kb
 *   subworkflows/local/binning.nf             multi-sample coverage, MetaBAT2 + MaxBin2 + CONCOCT, DAS Tool
 *   subworkflows/local/mag_analysis.nf        CheckM2, MIMAG tiers, GTDB-Tk, dRep, CoverM, tree, AMRFinderPlus, dbCAN
 *   subworkflows/local/contig_annotation.nf   all contigs: CARD homolog search, geNomad
 *   subworkflows/local/utils_autoshotgun.nf   samplesheet reading, --help, step plan
 *   modules/local/                            one process per tool
 *
 * A step whose database is not given is skipped (listed at the start of the run).
 */
nextflow.enable.dsl = 2

include { AUTOSHOTGUN      } from './workflows/autoshotgun'
include { helpMessage      } from './subworkflows/local/utils_autoshotgun'
include { readSamplesheet  } from './subworkflows/local/utils_autoshotgun'
include { sampleMetadata   } from './subworkflows/local/utils_autoshotgun'
include { draftSamplesheet } from './subworkflows/local/utils_autoshotgun'
include { stepPlan         } from './subworkflows/local/utils_autoshotgun'
include { checkStudy       } from './subworkflows/local/utils_autoshotgun'

workflow {
    if (params.help) {
        helpMessage()
    } else if (params.input == null) {
        error "Missing required parameter: --input. Use --help."
    } else if (file(params.input).isDirectory()) {
        draftSamplesheet(file(params.input))
    } else {
        checkStudy()
        def samples = readSamplesheet(params.input)
        nextflow.Global.session.classLoader.loadClass('RunReport').writeRunInfo(params.input)
        stepPlan()
        // lib/ classes are loaded by name: `nextflow lint` in 25.10 does not know them and reports "not defined"
        nextflow.Global.session.classLoader.loadClass('TrubaQueue').checkLimits()    // -profile truba: warns if this run could reach TRUBA's limit on submitted jobs
        AUTOSHOTGUN(samples, sampleMetadata(params.input))
    }

    // -profile truba: which tasks fitted on debug and where the others went (pipeline_info/truba_queue_report.md)
    // at the end: pipeline_info/run_performance.{md,html} and summary/results_overview.{md,html}
    // (-profile truba also: pipeline_info/truba_queue_report.md)
    workflow.onComplete {
        nextflow.Global.session.classLoader.loadClass('TrubaQueue').onComplete()     // does nothing without -profile truba
        nextflow.Global.session.classLoader.loadClass('RunReport').onComplete()
    }
}
