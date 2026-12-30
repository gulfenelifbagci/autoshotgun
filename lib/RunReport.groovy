/*
 * Two reports written at the end of every run (main.nf, workflow.onComplete), as Markdown and HTML:
 *
 *   <outdir>/pipeline_info/run_performance.{md,html}  how the run went: wall time, core-hours asked and used,
 *                                                      CPU efficiency and memory per stage, step and sample,
 *                                                      failed attempts, the longest tasks, queue waits
 *   <outdir>/summary/results_overview.{md,html}        what came out: reads, assembly, MAGs, species, resistance
 *                                                      genes, mobile elements, CAZymes, read-based profiles;
 *                                                      under each table, the files with the details
 *
 * Both read only what the run already wrote (pipeline_info/trace.tsv and the summary tables), so they can be
 * written again at any time. Nothing here may stop a run: an error is logged and the report is skipped.
 */
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import org.slf4j.Logger
import org.slf4j.LoggerFactory

class RunReport {

    static final Logger log = LoggerFactory.getLogger('nextflow.RunReport')
    static final DateTimeFormatter SHOW = DateTimeFormatter.ofPattern('yyyy-MM-dd HH:mm')
    static final List<String> STAGES = ['READ_PREPARATION', 'READ_PROFILING', 'ASSEMBLY', 'BINNING', 'MAG_ANALYSIS',
                                        'CONTIG_ANNOTATION', 'REPORTING']
    static final Map<String, String> STAGE_NAME = [READ_PREPARATION: 'Read preparation', READ_PROFILING: 'Read-based profiles',
            ASSEMBLY: 'Assembly', BINNING: 'Binning', MAG_ANALYSIS: 'MAG analysis', CONTIG_ANNOTATION: 'Contig annotation',
            REPORTING: 'Summary and reports']

    /**
     * At the start of a run: a record of how it was started, in pipeline_info/run_info/<date>_<run name>/, so a results
     * folder says what produced it: the command, every parameter, the samplesheet, the pipeline commit.
     */
    private static String hostName() {
        try { return java.net.InetAddress.localHost.hostName } catch (Throwable ignored) { return System.getenv('HOSTNAME') ?: 'unknown' }
    }

    /** Containers pin every tool; conda resolves afresh and can give another build on another day. */
    private static String softwareKind(def wf) {
        String prof = (wf?.profile ?: '') as String
        for (String k : ['apptainer', 'singularity', 'docker', 'podman']) if (prof.contains(k)) return "${k} (tool versions pinned by the image)"
        if (prof.contains('conda') || prof.contains('mamba')) return 'conda (NOT pinned: another run can resolve other builds)'
        return prof ?: 'unknown'
    }

    static void writeRunInfo(def input) {
        try {
            def session = nextflow.Global.session
            def wf = session?.workflowMetadata
            String stamp = LocalDateTime.now().format(DateTimeFormatter.ofPattern('yyyy-MM-dd_HHmm'))
            Path dir = outdir().resolve("pipeline_info/run_info/${stamp}_${wf?.runName ?: 'run'}")
            Files.createDirectories(dir)
            Files.write(dir.resolve('command.txt'), ((wf?.commandLine ?: '') + '\n').getBytes('UTF-8'))
            Map p = new TreeMap(session?.params ?: [:])
            Files.write(dir.resolve('params.json'), groovy.json.JsonOutput.prettyPrint(groovy.json.JsonOutput.toJson(p.collectEntries { k, v -> [k, v?.toString()] })).getBytes('UTF-8'))
            Path sheet = input ? Paths.get(input.toString()).toAbsolutePath() : null
            if (sheet && Files.isRegularFile(sheet)) Files.copy(sheet, dir.resolve('samplesheet' + (sheet.fileName.toString().endsWith('.tsv') ? '.tsv' : '.csv')), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
            String projectDir = (session?.baseDir ?: Paths.get('.')).toString()
            String commit = git(projectDir, ['rev-parse', 'HEAD'])
            String branch = git(projectDir, ['rev-parse', '--abbrev-ref', 'HEAD'])
            String dirty = git(projectDir, ['status', '--porcelain', '--untracked-files=no'])
            Files.write(dir.resolve('pipeline.txt'), ([
                "pipeline folder: ${projectDir}",
                "version: ${wf?.manifest?.version ?: '-'}",
                "git commit: ${commit ?: 'unknown (not a git clone)'}${branch ? " (${branch})" : ''}",
                dirty ? "local changes (not committed):\n${dirty}" : 'local changes: none',
                "Nextflow: ${wf?.nextflow?.version ?: '-'}",
                "profile: ${wf?.profile ?: '-'}",
                "started in: ${wf?.launchDir ?: '-'}",
                "work folder: ${wf?.workDir ?: '-'}",
                "resumed: ${wf?.resume ? 'yes' : 'no'}",
                '',
                // The machine decides the core count of any step that is not pinned, and several tools give a
                // different answer at a different core count. Two runs of the same data that disagree are compared
                // against these lines first.
                'machine:',
                "  host: ${hostName()}",
                "  cores visible to Nextflow: ${Runtime.runtime.availableProcessors()}",
                "  max_cpus / max_memory: ${session?.params?.max_cpus ?: 'not set (the machine decides)'} / ${session?.params?.max_memory ?: 'not set (the machine decides)'}",
                "  assembly_cpus / pinned_cpus: ${session?.params?.assembly_cpus ?: '-'} / ${session?.params?.pinned_cpus ?: '-'}",
                "  software: ${softwareKind(wf)}",
            ].join('\n') + '\n').getBytes('UTF-8'))
        } catch (Throwable e) {
            log.warn("RunReport: run record not written (${e.class.simpleName}: ${e.message})")
        }
    }

    private static String git(String dir, List<String> args) {
        try {
            Process p = new ProcessBuilder(['git', '-C', dir] + args).redirectErrorStream(true).start()
            String out = p.inputStream.getText('UTF-8').trim()
            return p.waitFor() == 0 ? out : null
        } catch (Throwable ignored) { return null }
    }

    /** true once checkStudy() passed and the run record was written: only then do the end-of-run reports belong anywhere */
    static boolean realRun() { Files.isDirectory(outdir().resolve('pipeline_info/run_info')) }

    static void onComplete() {
        if (!realRun()) return      // --help, a samplesheet draft, or a run stopped by the --study checks
        def lines = []
        try { lines << "Run performance: ${writePerformance()}" } catch (Throwable e) { log.warn("RunReport: run performance report not written (${e.class.simpleName}: ${e.message})") }
        try { lines << "Results overview: ${writeResults()}" } catch (Throwable e) { log.warn("RunReport: results overview not written (${e.class.simpleName}: ${e.message})") }
        if (lines) log.info(lines.join('\n'))
    }

    // ======================================================================================
    // Run performance
    // ======================================================================================

    static String writePerformance() {
        List<Map> trace = readTrace()
        def wf = nextflow.Global.session?.workflowMetadata
        StringBuilder s = new StringBuilder()
        s << "# Run performance\n\n"
        s << table(['', ''], [
            ['run', "`${wf?.runName ?: '-'}`${wf?.resume ? ' (resumed with -resume)' : ''}"],
            ['result', wf ? (wf.success ? 'succeeded' : "**failed**${wf.errorMessage ? ': ' + oneLine(wf.errorMessage as String) : ''}") : '-'],
            ['started / finished', "${fmtTime(wf?.start)} / ${fmtTime(wf?.complete)}"],
            ['wall time of this launch', wf?.duration ? hm((wf.duration.toMillis() as long) / 3_600_000d) : '-'],
            ['profile', "`${wf?.profile ?: '-'}`"],
            ['Nextflow', "${wf?.nextflow?.version ?: '-'}"],
            ['tasks', taskCounts(trace, wf)],
        ])
        s << "\n"
        if (!trace) {
            s << "No trace file was found, so there is nothing to measure.\n"
            return save('pipeline_info', 'run_performance', s.toString())
        }

        List<Map> done = trace.findAll { it.status in ['COMPLETED', 'CACHED'] }
        List<Map> failed = trace.findAll { it.status in ['FAILED', 'ABORTED'] }
        boolean haveCpus = trace.any { it.cpus != null }

        s << "**How to read this.** *Core-hours asked* = cores of the job × its run time; *core-hours used* = CPU use measured " +
             "by Nextflow (`%cpu`) × run time; *CPU efficiency* = used ÷ asked. TRUBA warns when a job keeps much less busy than it " +
             "asked for, so steps below 50 % are marked. Tasks taken from the cache (`-resume`) are counted with the values of the " +
             "launch that ran them.\n\n"

        // ---- totals ----
        double asked = sum(done) { coreH(it) }, used = sum(done) { usedH(it) }, wasted = sum(failed) { coreH(it) }
        Map longest = done.max { it.realtimeH ?: 0 }
        def span = spanH(done)
        s << "## Totals\n\n"
        s << table(['', ''], [
            ['wall time of all tasks (first start → last end, cached included)', span != null ? hm(span) : '-'],
            ['task run time, summed', hm(sum(done) { it.realtimeH ?: 0 })],
            ['core-hours asked', haveCpus ? num(asked, 0) : 'n/a (no `cpus` column in the trace)'],
            ['core-hours used', num(used, 0)],
            ['CPU efficiency', haveCpus && asked > 0 ? pct(used / asked) : 'n/a'],
            ['core-hours in failed attempts', failed ? "${num(wasted, 1)} (${failed.size()} attempts, see below)" : '0'],
            ['longest task', longest ? "${longest.name} — ${hm(longest.realtimeH as double)}" : '-'],
        ])
        s << "\n"

        // ---- by stage ----
        s << "## By stage\n\n"
        def byStage = done.groupBy { it.stage }
        List rows = []
        (STAGES + (byStage.keySet() - STAGES)).findAll { byStage[it] }.each { st ->
            List<Map> t = byStage[st]
            double a = sum(t) { coreH(it) }, u = sum(t) { usedH(it) }
            rows << [STAGE_NAME[st] ?: st, t.size(), hm(spanH(t)), hm(sum(t) { it.realtimeH ?: 0 }), haveCpus ? num(a, 1) : 'n/a', num(u, 1),
                     haveCpus && a > 0 ? pct(u / a) : 'n/a', gb(t.collect { it.peakGb ?: 0d }.max() as double)]
        }
        s << table(['stage', 'tasks', 'wall time', 'task time', 'core-h asked', 'core-h used', 'CPU eff.', 'peak memory'], rows)
        s << "\nWall time of a stage: from its first task's start to its last task's end; stages overlap.\n\n"

        // ---- by step ----
        s << "## By step\n\n"
        rows = []
        done.groupBy { it.step }.collect { step, t ->
            double a = sum(t) { coreH(it) }, u = sum(t) { usedH(it) }
            List<Double> rt = t.collect { (it.realtimeH ?: 0d) as double }.sort()
            List cores = t.collect { it.cpus }.findAll { it != null }.unique().sort()
            double busy = percentile(t.collect { ((it.cpuPct ?: 0d) as double) / 100d }, 0.9)
            double memAsk = (t.collect { (it.memoryGb ?: 0d) as double }.max() ?: 0d) as double
            double memPeak = (t.collect { (it.peakGb ?: 0d) as double }.max() ?: 0d) as double
            List<String> note = []
            if (haveCpus && a > 0 && u / a < 0.5 && cores) note << "keeps ~${Math.max(1, Math.round(busy) as int)} of ${cores.max()} cores busy"
            if (memAsk >= 8 && memPeak > 0 && memPeak < 0.25 * memAsk) note << "peak ${gb(memPeak)} of ${gb(memAsk)}"
            [step, STAGE_NAME[t[0].stage as String] ?: t[0].stage, t.size(), cores ? cores.join('/') : '?', "${hm(median(rt))} / ${hm(rt.max() ?: 0d)}",
             haveCpus ? num(a, 1) : 'n/a', num(u, 1), haveCpus && a > 0 ? pct(u / a) : 'n/a', "${memAsk ? gb(memAsk) : '-'} / ${gb(memPeak)}", note.join('; '), a]
        }.sort { -(it[10] as double) }.each { rows << it.take(10) }
        s << table(['step', 'stage', 'tasks', 'cores', 'run time median / max', 'core-h asked', 'core-h used', 'CPU eff.', 'memory asked / peak', 'note'], rows)
        s << "\nOn TRUBA the cores and memory of each step are set in `conf/truba.config` (`ext.truba`): the *note* column shows where they could be lower.\n\n"

        // ---- by sample ----
        def bySample = done.findAll { it.sample }.groupBy { it.sample }
        if (bySample) {
            s << "## By sample\n\n"
            rows = bySample.keySet().sort().collect { smp ->
                List<Map> t = bySample[smp]
                Map top = t.max { it.realtimeH ?: 0 }
                [smp, t.size(), hm(sum(t) { it.realtimeH ?: 0 }), haveCpus ? num(sum(t) { coreH(it) }, 1) : 'n/a', num(sum(t) { usedH(it) }, 1),
                 "${top.step} (${hm(top.realtimeH as double)})"]
            }
            s << table(['sample', 'tasks', 'task time', 'core-h asked', 'core-h used', 'longest step'], rows)
            s << "\nBOWTIE2_MAP tasks are counted under the assembly they map to (`A<-B`: reads of B on the assembly of A).\n\n"
        }

        // ---- failed attempts ----
        if (failed) {
            s << "## Failed attempts\n\n"
            rows = failed.collect { [it.step, it.tag ?: '', it.attempt ?: '', it.exit ?: '', it.queue ?: '', hm((it.realtimeH ?: 0d) as double), num(coreH(it), 1)] }
            s << table(['step', 'tag', 'attempt', 'exit', 'queue', 'run time', 'core-h'], rows)
            Path tq = outdir().resolve('pipeline_info/truba_queue_report.md')
            s << "\n${Files.exists(tq) ? 'Why each TRUBA job stopped and where it went next: `' + rel(tq) + '`. ' : ''}Exit 140: time limit; 137: out of memory.\n\n"
        }

        // ---- longest tasks ----
        s << "## Longest tasks\n\n"
        rows = done.sort { -((it.realtimeH ?: 0d) as double) }.take(10).collect {
            [it.name, it.queue ?: '', it.cpus ?: '?', hm((it.realtimeH ?: 0d) as double), it.waitH != null ? hm(it.waitH as double) : '-',
             it.cpus ? pct(((it.cpuPct ?: 0d) as double) / 100d / (it.cpus as int)) : '-']
        }
        s << table(['task', 'queue', 'cores', 'run time', 'waited in queue', 'CPU eff.'], rows)
        s << "\n"

        // ---- queue waits ----
        def withWait = done.findAll { it.status == 'COMPLETED' && it.waitH != null && it.queue }
        if (withWait) {
            s << "## Waiting in the queue (tasks run in this launch)\n\n"
            rows = withWait.groupBy { it.queue }.collect { q, t ->
                List<Double> w = t.collect { it.waitH as double }.sort()
                [q, t.size(), hm(median(w)), hm(w.max())]
            }
            s << table(['queue', 'tasks', 'median wait', 'longest wait'], rows)
            s << "\nWait: from submission to start. With a SLURM queue it includes the time the job waited for nodes.\n\n"
        }

        s << "## Files\n\n"
        s << "- `${rel(outdir().resolve('pipeline_info/trace.tsv'))}`: one row per task attempt (the numbers above)\n"
        s << "- `${rel(outdir().resolve('pipeline_info/report.html'))}`, `${rel(outdir().resolve('pipeline_info/timeline.html'))}`: Nextflow's own report and timeline\n"
        Path tq = outdir().resolve('pipeline_info/truba_queue_report.md')
        if (Files.exists(tq)) s << "- `${rel(tq)}`: which steps fitted on TRUBA's debug queue and where the others went\n"
        return save('pipeline_info', 'run_performance', s.toString())
    }

    private static String taskCounts(List<Map> trace, def wf) {
        int ran = trace.count { it.status == 'COMPLETED' } as int
        int cached = trace.count { it.status == 'CACHED' } as int
        int failed = trace.count { it.status in ['FAILED', 'ABORTED'] } as int
        return "${ran} run in this launch, ${cached} taken from the cache, ${failed} failed attempts"
    }

    // ======================================================================================
    // Results overview
    // ======================================================================================

    static String writeResults() {
        Path out = outdir()
        def wf = nextflow.Global.session?.workflowMetadata
        StringBuilder s = new StringBuilder()
        List<Map> samples = readTsv(out.resolve('summary/sample_summary.tsv'))
        List<Map> mags = readTsv(out.resolve('summary/mag_catalog.tsv'))
        List<Map> clusters = readTsv(out.resolve('summary/species_clusters.tsv'))
        List<Map> abund = readTsv(out.resolve('summary/species_abundance.tsv'))
        List<Map> card = readTsv(out.resolve('summary/card_hits.tsv'))
        List<Map> amr = readTsv(out.resolve('summary/amr_mag_hits.tsv'))
        List<Map> caz = readTsv(out.resolve('summary/cazymes_per_mag.tsv'))
        Map<String, Map> genomad = genomadCounts(out.resolve('mobile_elements/genomad'))
        Map mpa = metaphlan(out.resolve('read_based/metaphlan/merged_species_table.txt'))
        Integer pathways = humannPathways(out.resolve('read_based/humann/merged/pathabundance.tsv'))

        s << "# Results overview\n\n"
        s << "Run `${wf?.runName ?: '-'}`, ${fmtTime(wf?.complete ?: LocalDateTime.now())}. All paths are inside `${rel(out)}/`. " +
             "The full QC report is `${rel(out.resolve('multiqc/multiqc_report.html'))}`.\n\n"

        // ---- at a glance ----
        s << "## At a glance\n\n"
        List rows = []
        rows << ['samples', samples ? samples.size() : '–']
        if (samples) {
            rows << ['read pairs: raw → clean (total)', "${big(sum(samples) { dbl(it.Read_pairs) })} → ${big(sum(samples) { dbl(it.Pairs_clean) })}"]
            rows << ['host reads, median per sample', samples[0].containsKey('Host_pct') ? "${num(median(samples.collect { dbl(it.Host_pct) }), 1)} %" : '–']
            String ck = samples[0].keySet().find { it.startsWith('Contigs_ge_') }
            if (ck) rows << ["contigs ≥ ${ck.replace('Contigs_ge_', '')} bp (total)", big(sum(samples) { dbl(it[ck]) })]
        }
        rows << ['MAGs: high / medium quality', mags ? "${mags.count { it.Tier == 'HQ' }} / ${mags.count { it.Tier == 'MQ' }}"
                 : (samples && samples[0].containsKey('HQ_MAGs') ? "${big(sum(samples) { dbl(it.HQ_MAGs) })} / ${big(sum(samples) { dbl(it.MQ_MAGs) })}" : notRun('MAGs'))]
        rows << ['species clusters (95 % ANI)', clusters ? clusters.size() : '–']
        if (mags) rows << ['MAGs of novel species (no GTDB species)', mags.count { it.Novel_species == 'yes' }]
        rows << ['resistance gene hits on contigs (CARD): all / whole genes', card ? "${card.size()} / ${card.count { it.Whole_gene == 'yes' }}" : '–']
        rows << ['resistance genes in MAGs (AMRFinderPlus)', amr ? amr.count { (it.Type ?: 'AMR') == 'AMR' } : '–']
        if (genomad) rows << ['plasmid / viral contigs (geNomad)', "${genomad.values().sum { it.plasmid } } / ${genomad.values().sum { it.virus } }"]
        if (caz) rows << ['CAZymes in MAGs', big(sum(caz) { dbl(it.Total) })]
        if (mpa) rows << ['species found by MetaPhlAn (all samples)', mpa.species]
        if (pathways != null) rows << ['pathways found by HUMAnN', pathways]
        s << table(['', ''], rows)
        s << "\n"

        // ---- 1. reads and assembly ----
        s << "## 1. Reads and assembly\n\n"
        if (samples) {
            Map<String, String> n50 = metaquastRow(out.resolve('assembly/metaquast/report.tsv'), 'N50')
            String ck = samples[0].keySet().find { it.startsWith('Contigs_ge_') }
            rows = samples.collect { r ->
                [r.Sample, big(dbl(r.Read_pairs)), big(dbl(r.Pairs_after_trimming)), big(dbl(r.Pairs_clean)), r.Host_pct ?: '–',
                 ck ? big(dbl(r[ck])) : '–', n50[r.Sample as String] ? big(dbl(n50[r.Sample as String])) : '–',
                 r.DAS_Tool_bins ?: '–', r.HQ_MAGs ?: '–', r.MQ_MAGs ?: '–']
            }
            s << table(['sample', 'read pairs', 'after trimming', 'clean', '% host', ck ? "contigs ≥ ${ck.replace('Contigs_ge_', '')} bp" : 'contigs', 'N50', 'DAS Tool bins', 'HQ MAGs', 'MQ MAGs'], rows)
        } else s << "No sample summary.\n"
        s << details(out, ['summary/sample_summary.tsv': 'this table, with any extra samplesheet columns',
                           'reads/prepare/': 'runs joined, MD5 checks', 'reads/host_removal/': 'reads before and after host removal',
                           'qc/fastqc/': 'FastQC: raw, trimmed, clean', 'assembly/metaspades/': 'contigs and SPAdes logs',
                           'assembly/metaquast/report.tsv': 'assembly statistics (N50, length)', 'multiqc/multiqc_report.html': 'all QC in one page'])

        // ---- 2. MAGs ----
        s << "## 2. MAGs\n\n"
        if (mags) {
            rows = ['HQ', 'MQ'].collect { tier ->
                List<Map> m = mags.findAll { it.Tier == tier }
                [tier == 'HQ' ? 'high quality' : 'medium quality', m.size(),
                 m ? num(median(m.collect { dbl(it.Completeness) }), 1) : '–', m ? num(median(m.collect { dbl(it.Contamination) }), 1) : '–',
                 m ? num(median(m.collect { dbl(it.Genome_Size) }) / 1e6, 2) : '–', m.count { it.Novel_species == 'yes' }]
            }
            s << table(['tier', 'MAGs', 'completeness % (median)', 'contamination % (median)', 'size Mb (median)', 'novel species'], rows)
            s << "\n**By phylum**\n\n"
            rows = mags.groupBy { it.Phylum ?: 'unclassified' }.collect { ph, m ->
                [ph ?: 'unclassified', m.size(), m.count { it.Tier == 'HQ' }, m.count { it.Tier == 'MQ' }, m.collect { it.Species_cluster }.unique().size(), m.count { it.Novel_species == 'yes' }]
            }.sort { -(it[1] as int) }
            s << table(['phylum', 'MAGs', 'HQ', 'MQ', 'species clusters', 'novel species'], rows)
        } else s << notRun('MAGs') + ".\n"
        s << details(out, ['summary/mag_catalog.tsv': 'one row per MAG: quality, taxonomy, cluster, resistance genes, mobile elements, CAZymes',
                           'mags/HQ/': 'HQ MAG FASTA files', 'mags/MQ/': 'MQ MAG FASTA files', 'mags/checkm2/': 'CheckM2 quality of every bin',
                           'mags/gtdbtk/': 'GTDB-Tk classification', 'mags/tree/': 'phylogenetic tree of the MAGs'])

        // ---- 3. species ----
        s << "## 3. Species clusters and abundance\n\n"
        if (clusters) {
            Map<String, Map> ab = abund.findAll { it.Representative && it.Representative != 'unmapped' }.collectEntries { [it.Representative, it] }
            List<String> sampleCols = abund ? (abund[0].keySet() - ['Representative', 'GTDB_species']).toList() : []
            rows = clusters.collect { c ->
                Map a = ab[c.Representative as String]
                List<Double> v = a ? sampleCols.collect { dbl(a[it]) } : []
                [c.Cluster, c.GTDB_species ?: '–', c.N_MAGs, c.N_samples, v ? num(v.sum() / v.size(), 2) : '–', v ? num(v.max(), 2) : '–',
                 (c.Same_GTDB_species ?: '').startsWith('NO') ? 'check' : '', v ? v.sum() / v.size() : 0d]
            }.sort { -(it[7] as double) }
            int flagged = rows.count { it[6] == 'check' } as int
            s << "${clusters.size()} species cluster${clusters.size() == 1 ? '' : 's'}; the 20 most abundant (mean relative abundance over all samples):\n\n"
            s << table(['cluster', 'GTDB species', 'MAGs', 'samples', 'mean %', 'max %', ''], rows.take(20).collect { it.take(7) })
            Map unm = abund.find { it.Representative == 'unmapped' }
            if (unm) {
                List<Double> v = sampleCols.collect { dbl(unm[it]) }
                s << "\nReads in no representative MAG: ${num(median(v), 1)} % (median per sample)."
            }
            if (flagged) s << " ${flagged} clusters hold MAGs of more than one GTDB species (`check`): look at them by hand."
            s << "\n"
        } else s << notRun('species clusters') + ".\n"
        s << details(out, ['summary/species_clusters.tsv': 'every cluster and its members', 'summary/species_abundance.tsv': 'abundance of each representative in each sample',
                           'mags/drep/': 'dRep clusters and representative genomes', 'mags/coverm/': 'CoverM output per sample'])

        // ---- 4. resistance genes ----
        s << "## 4. Antibiotic resistance genes\n\n"
        s << "### On all contigs (CARD)\n\n"
        if (card) {
            rows = card.groupBy { it.Sample }.collect { smp, h ->
                [smp, h.size(), h.count { it.Whole_gene == 'yes' }, h.count { it.Location == 'in_MAG' }, h.count { it.Location == 'unbinned' },
                 h.count { it.Location == 'short_contig' }, h.count { it.Mobile_element && it.Mobile_element != 'NA' && it.Mobile_element != '' }]
            }.sort { it[0] }
            s << table(['sample', 'hits', 'whole genes', 'in a MAG', 'unbinned contig', 'short contig', 'on plasmid / virus'], rows)
            Map<String, List<Map>> byClass = [:]
            card.each { h -> (h.Drug_class ?: 'unknown').split(';').collect { it.trim() }.findAll { it }.unique().each { cl -> byClass.computeIfAbsent(cl) { [] } << h } }
            s << "\n**Drug classes** (a gene can count in several):\n\n"
            rows = byClass.collect { cl, h -> [cl, h.size(), h.count { it.Whole_gene == 'yes' }, h.collect { it.Sample }.unique().size()] }.sort { -(it[1] as int) }.take(15)
            s << table(['drug class', 'hits', 'whole genes', 'samples'], rows)
        } else s << "No CARD results.\n"
        s << "\n### In MAGs (AMRFinderPlus)\n\n"
        if (amr) {
            rows = amr.groupBy { it.Class ?: '–' }.collect { cl, h -> [cl, h.size(), h.collect { it.MAG }.unique().size(), h.collect { it.Sample }.unique().size(), h.collect { it.Gene }.unique().take(6).join(', ')] }
                    .sort { -(it[1] as int) }
            s << table(['class', 'genes found', 'MAGs', 'samples', 'genes'], rows)
        } else s << "No AMRFinderPlus results.\n"
        s << details(out, ['summary/card_hits.tsv': 'every CARD hit: identity, coverage, location (MAG / unbinned / short contig), mobile element',
                           'summary/amr_mag_hits.tsv': 'every AMRFinderPlus hit in a MAG', 'contig_args/diamond/': 'raw DIAMOND hits per sample',
                           'mags/amrfinderplus/': 'AMRFinderPlus output per MAG'])

        // ---- 5. mobile elements ----
        s << "## 5. Plasmids and viruses (geNomad)\n\n"
        if (genomad) {
            Map<String, Integer> argMobile = card ? card.findAll { it.Mobile_element && !(it.Mobile_element in ['NA', '']) }.countBy { it.Sample as String } : [:]
            rows = genomad.keySet().sort().collect { smp -> [smp, genomad[smp].plasmid, genomad[smp].virus, argMobile[smp] ?: 0] }
            s << table(['sample', 'plasmid contigs', 'viral contigs', 'CARD hits on them'], rows)
        } else s << notRun('geNomad') + ".\n"
        s << details(out, ['mobile_elements/genomad/': 'plasmid and virus summaries per sample (scores, genes, topology)'])

        // ---- 6. CAZymes ----
        if (caz) {
            s << "## 6. CAZymes (dbCAN)\n\n"
            List<String> cls = ['GH', 'GT', 'PL', 'CE', 'AA', 'CBM'].findAll { caz[0].containsKey(it) }
            s << table(cls + ['total'], [cls.collect { c -> big(sum(caz) { dbl(it[c]) }) } + [big(sum(caz) { dbl(it.Total) })]])
            s << "\n**MAGs with the most CAZymes**\n\n"
            Map<String, Map> magInfo = mags.collectEntries { [it.MAG, it] }
            rows = caz.sort { -dbl(it.Total) }.take(10).collect { r -> [r.MAG, magInfo[r.MAG as String]?.Species ?: magInfo[r.MAG as String]?.Genus ?: '–', r.Total] + cls.collect { r[it] } }
            s << table(['MAG', 'species', 'total'] + cls, rows)
            s << details(out, ['summary/cazymes_per_mag.tsv': 'CAZyme counts per MAG and class', 'mags/dbcan/': 'dbCAN output'])
        }

        // ---- 7. read-based ----
        s << "## ${caz ? 7 : 6}. Read-based profiles\n\n"
        if (mpa) {
            rows = (mpa.perSample as Map).collect { smp, n -> [smp, n] }
            s << "**MetaPhlAn**: species with reads, per sample\n\n"
            s << table(['sample', 'species'], rows)
            s << "\nMost abundant species (mean relative abundance):\n\n"
            s << table(['species', 'mean %', 'samples'], (mpa.top as List))
        } else s << "MetaPhlAn: ${notRun('MetaPhlAn')}.\n"
        if (pathways != null) s << "\n**HUMAnN**: ${pathways} pathways with reads in at least one sample.\n"
        s << details(out, ['read_based/metaphlan/merged_abundance_table.txt': 'MetaPhlAn, all ranks, all samples',
                           'read_based/metaphlan/merged_species_table.txt': 'MetaPhlAn, species only',
                           'read_based/humann/merged/': 'HUMAnN gene families and pathways, all samples (CPM, relative abundance, KEGG Orthology)'])

        s << "\nHow each number is made: `docs/output.md` and `docs/methods.md` in the pipeline.\n"
        return save('summary', 'results_overview', s.toString())
    }

    private static String notRun(String what) { "not in this run" }

    private static String details(Path out, Map<String, String> files) {
        List<String> found = files.findAll { f, what -> Files.exists(out.resolve(f)) }.collect { f, what ->
            "- `${rel(out.resolve(f))}${f.endsWith('/') ? '/' : ''}`: ${what}".toString()
        }
        return found ? "\n*Details:*\n" + found.join('\n') + "\n\n" : "\n"
    }

    private static Map<String, Map> genomadCounts(Path dir) {
        Map<String, Map> m = [:]
        if (!Files.isDirectory(dir)) return m
        dir.toFile().eachFileMatch(~/.*_(plasmid|virus)_summary\.tsv/) { f ->
            def g = (f.name =~ /(.*)_(plasmid|virus)_summary\.tsv/)
            g.find()
            Map e = m.computeIfAbsent(g.group(1)) { [plasmid: 0, virus: 0] }
            e[g.group(2)] = Math.max(0, f.readLines().findAll { it.trim() }.size() - 1)
        }
        return m
    }

    private static Map<String, String> metaquastRow(Path f, String metric) {
        if (!Files.exists(f)) return [:]
        List<String> lines = f.readLines('UTF-8')
        if (!lines) return [:]
        List<String> head = lines[0].split('\t') as List
        String row = lines.find { it.split('\t')[0].trim() == metric }
        if (!row) return [:]
        List<String> v = row.split('\t') as List
        Map<String, String> m = [:]
        head.eachWithIndex { h, i -> if (i > 0 && i < v.size()) m[h.replaceAll(/(_contigs.*|\.fa.*)$/, '')] = v[i] }
        return m
    }

    private static Map metaphlan(Path f) {
        if (!Files.exists(f)) return null
        List<String> lines = f.readLines('UTF-8').findAll { it.trim() && !it.startsWith('#') }
        if (lines.size() < 2) return null
        List<String> head = lines[0].split('\t') as List
        List<String> smp = head.drop(1).collect { it.replaceAll(/(_profile|_metaphlan|\.txt)$/, '') }
        Map<String, Integer> per = [:]
        smp.each { per[it] = 0 }
        List top = []
        lines.drop(1).each { l ->
            List<String> v = l.split('\t') as List
            List<Double> x = v.drop(1).collect { dbl(it) }
            x.eachWithIndex { val, i -> if (val > 0 && i < smp.size()) per[smp[i]]++ }
            String name = v[0].tokenize('|')[-1].replaceFirst(/^s__/, '').replace('_', ' ')
            if (x) top << [name, x.sum() / x.size(), x.count { it > 0 }]
        }
        return [species: lines.size() - 1, perSample: per,
                top: top.sort { -(it[1] as double) }.take(15).collect { [it[0], num(it[1] as double, 2), it[2]] }]
    }

    private static Integer humannPathways(Path f) {
        if (!Files.exists(f)) return null
        return f.readLines('UTF-8').drop(1).count { l -> String id = l.split('\t')[0]; !id.contains('|') && !(id in ['UNMAPPED', 'UNINTEGRATED']) && !id.startsWith('#') } as Integer
    }

    // ======================================================================================
    // Trace
    // ======================================================================================

    static List<Map> readTrace() {
        def cfg = nextflow.Global.session?.config?.trace?.file
        Path f = (cfg ? Paths.get(cfg as String) : outdir().resolve('pipeline_info/trace.tsv')).toAbsolutePath()
        return Files.exists(f) ? parseTrace(f) : []
    }

    static List<Map> parseTrace(Path f) {
        List<Map> raw = readTsv(f)
        return raw.collect { r ->
            String name = r.name ?: ''
            String process = r.process ?: name.replaceAll(/ \(.*\)$/, '')
            String tag = (r.tag && r.tag != '-') ? r.tag : ((name =~ /\((.*)\)$/).with { it.find() ? it.group(1) : null })
            List<String> parts = process.tokenize(':')
            String stage = parts.size() >= 3 ? parts[-2] : (parts.size() == 2 ? 'REPORTING' : stageOf(parts[-1]))
            Map m = [name: name.replaceFirst(/^AUTOSHOTGUN:([A-Z_]+:)?/, ''), step: parts ? parts[-1] : process, stage: stage, tag: tag,
                     sample: sampleOf(tag), status: r.status, exit: r.exit, attempt: r.attempt, queue: r.queue,
                     cpus: (r.cpus && r.cpus != '-') ? (r.cpus as int) : null,
                     memoryGb: bytesGb(r.memory), peakGb: bytesGb(r.peak_rss), realtimeH: hoursOf(r.realtime),
                     cpuPct: (r['%cpu'] && r['%cpu'] != '-') ? (r['%cpu'].replace('%', '') as double) : 0d]
            def sub = timeOf(r.submit), st = timeOf(r.start), co = timeOf(r.complete)
            Double durH = hoursOf(r.duration)
            // traces without start/complete columns: the job ended at submit + duration and ran for its realtime before that
            if (co == null && sub != null && durH != null) co = sub + (long) (durH * 3_600_000)
            if (st == null && co != null && m.realtimeH != null) st = co - (long) (m.realtimeH * 3_600_000)
            m.startMs = st; m.endMs = co
            m.waitH = (sub != null && st != null) ? (st - sub) / 3_600_000d : null
            m
        }
    }

    // processes without a subworkflow in their name (old traces): by step
    private static String stageOf(String step) {
        if (step ==~ /PREPARE_READS|FASTQC_.*|TRIMMOMATIC|MINIMAP2_INDEX|HOST_REMOVAL/) return 'READ_PREPARATION'
        if (step ==~ /METAPHLAN.*|HUMANN.*/) return 'READ_PROFILING'
        if (step ==~ /METASPADES|METAQUAST|FILTER_CONTIGS/) return 'ASSEMBLY'
        if (step ==~ /BOWTIE2_.*|JGI_DEPTH|METABAT2|MAXBIN2|CONCOCT|DASTOOL/) return 'BINNING'
        if (step ==~ /CHECKM2|MAG_FILTER|GTDBTK_.*|DREP|COVERM|IQTREE|PRODIGAL_MAGS|AMRFINDER|DBCAN/) return 'MAG_ANALYSIS'
        if (step ==~ /CARD_.*|GENOMAD|PRODIGAL_CONTIGS/) return 'CONTIG_ANNOTATION'
        return 'REPORTING'
    }

    private static String sampleOf(String tag) {
        String t = tag ? tag.tokenize(':')[0].split('<-')[0].trim() : ''
        return (!t || t =~ /\.(fa|fasta|fna|gz|mmi)$/) ? null : t
    }

    // ---- value parsers: human-readable trace (default) or raw numbers (trace.raw = true) ----

    static Double hoursOf(String s) {
        if (!s || s == '-') return null
        if (s ==~ /\d+/) return (s as long) / 3_600_000d                        // raw: milliseconds
        double sec = 0
        (s =~ /([\d.]+)\s*(ms|d|h|m|s)/).each { all, v, u -> sec += (v as double) * [ms: 0.001, s: 1, m: 60, h: 3600, d: 86400][u] }
        return sec / 3600d
    }

    static Double bytesGb(String s) {
        if (!s || s == '-' || s == '0') return s == '0' ? 0d : null
        if (s ==~ /\d+/) return (s as double) / (1024d * 1024 * 1024)            // raw: bytes
        def m = (s =~ /([\d.]+)\s*([KMGTP]?B)/)
        if (!m.find()) return null
        return (m.group(1) as double) * [B: 1 / 1024d / 1024 / 1024, KB: 1 / 1024d / 1024, MB: 1 / 1024d, GB: 1d, TB: 1024d, PB: 1024d * 1024][m.group(2)]
    }

    static Long timeOf(String s) {
        if (!s || s == '-') return null
        if (s ==~ /\d+/) return s as long
        try {
            return LocalDateTime.parse(s.trim(), DateTimeFormatter.ofPattern('yyyy-MM-dd HH:mm:ss.SSS')).atZone(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
        } catch (Throwable ignored) { return null }
    }

    private static double coreH(Map t) { t.cpus ? (t.cpus as int) * ((t.realtimeH ?: 0d) as double) : 0d }
    private static double usedH(Map t) { ((t.cpuPct ?: 0d) as double) / 100d * ((t.realtimeH ?: 0d) as double) }

    private static Double spanH(List<Map> t) {
        def s = t.collect { it.startMs }.findAll { it != null }, e = t.collect { it.endMs }.findAll { it != null }
        return (s && e) ? (e.max() - s.min()) / 3_600_000d : null
    }

    // ======================================================================================
    // Output: Markdown and the same as HTML
    // ======================================================================================

    private static String save(String sub, String name, String md) {
        Path dir = outdir().resolve(sub)
        Files.createDirectories(dir)
        Files.write(dir.resolve(name + '.md'), md.getBytes('UTF-8'))
        Files.write(dir.resolve(name + '.html'), html(md, name.replace('_', ' ')).getBytes('UTF-8'))
        return rel(dir.resolve(name + '.html'))
    }

    static String table(List head, List<List> rows) {
        StringBuilder s = new StringBuilder()
        s << '| ' + head.collect { cell(it) }.join(' | ') + ' |\n'
        s << '|' + head.collect { '---' }.join('|') + '|\n'
        rows.each { r -> s << '| ' + r.collect { cell(it) }.join(' | ') + ' |\n' }
        return s.toString()
    }

    private static String cell(def v) { v == null ? '' : v.toString().replace('|', '/').replace('\n', ' ') }

    /** Markdown subset written above (headings, tables, lists, paragraphs, `code`, **bold**, *italic*) to HTML. */
    static String html(String md, String title) {
        StringBuilder b = new StringBuilder()
        b << """<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>autoshotgun · ${esc(title)}</title>
<style>
body{font:14px/1.5 -apple-system,Segoe UI,Helvetica,Arial,sans-serif;max-width:1180px;margin:2em auto;padding:0 1em;color:#1f2328}
h1{font-size:1.7em;border-bottom:1px solid #d0d7de;padding-bottom:.3em}h2{font-size:1.3em;margin-top:1.8em;border-bottom:1px solid #eaeef2}
h3{font-size:1.1em}table{border-collapse:collapse;margin:.6em 0;font-size:13px}th,td{border:1px solid #d0d7de;padding:3px 8px;text-align:left;vertical-align:top}
th{background:#f6f8fa}tr:nth-child(even) td{background:#fbfcfd}td:not(:first-child){font-variant-numeric:tabular-nums}
code{background:#f3f4f6;padding:0 4px;border-radius:4px;font-size:12px}ul{margin:.3em 0}p{margin:.5em 0}
</style></head><body>
"""
        List<String> lines = md.readLines()
        int i = 0
        while (i < lines.size()) {
            String l = lines[i]
            if (l.startsWith('|')) {
                List<String> rows = []
                while (i < lines.size() && lines[i].startsWith('|')) rows << lines[i++]
                b << '<table>'
                rows.eachWithIndex { r, k ->
                    if (k == 1 && r ==~ /\|(-+\|)+/) return
                    List<String> c = r.substring(1, r.length() - 1).split(/ \| |\|/, -1).collect { it.trim() }
                    String tag = k == 0 ? 'th' : 'td'
                    if (k == 0 && c.every { !it }) return
                    b << '<tr>' + c.collect { "<${tag}>${inline(it)}</${tag}>" }.join('') + '</tr>'
                }
                b << '</table>\n'
                continue
            }
            if (l.startsWith('- ')) {
                b << '<ul>'
                while (i < lines.size() && (lines[i].startsWith('- ') || lines[i].startsWith('  '))) {
                    String item = lines[i++].replaceFirst(/^- /, '')
                    b << "<li>${inline(item.trim())}</li>"
                }
                b << '</ul>\n'
                continue
            }
            def h = (l =~ /^(#{1,3}) (.*)/)
            if (h.find()) { int n = h.group(1).length(); b << "<h${n}>${inline(h.group(2))}</h${n}>\n" }
            else if (l.trim()) b << "<p>${inline(l)}</p>\n"
            i++
        }
        b << '</body></html>\n'
        return b.toString()
    }

    private static String inline(String s) {
        esc(s).replaceAll(/`([^`]+)`/, '<code>$1</code>').replaceAll(/\*\*([^*]+)\*\*/, '<b>$1</b>').replaceAll(/(?<![*\w])\*([^*]+)\*(?![*\w])/, '<i>$1</i>')
    }

    private static String esc(String s) { s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;') }

    // ======================================================================================
    // Small helpers
    // ======================================================================================

    static List<Map> readTsv(Path f) {
        if (!f || !Files.exists(f)) return []
        List<String> lines = f.readLines('UTF-8').findAll { it.trim() }
        if (lines.size() < 2) return []
        List<String> head = lines[0].split('\t', -1) as List
        return lines.drop(1).collect { l ->
            List<String> v = l.split('\t', -1) as List
            Map m = [:]
            head.eachWithIndex { h, i -> m[h] = i < v.size() ? v[i] : '' }
            m
        }
    }

    private static Path outdir() { Paths.get((nextflow.Global.session?.params?.outdir ?: 'results') as String).toAbsolutePath().normalize() }

    private static String rel(Path p) {
        Path launch = Paths.get('').toAbsolutePath()
        try { return p.startsWith(launch) ? launch.relativize(p).toString() : p.toString() } catch (Throwable ignored) { return p.toString() }
    }

    private static double sum(List l, Closure<Number> f) { l ? (l.collect { (f.call(it) ?: 0) as double }.sum() as double) : 0d }
    private static double dbl(def v) { try { return v == null || v == '' || v == 'NA' ? 0d : (v.toString().replace(',', '') as double) } catch (Throwable ignored) { return 0d } }
    private static double median(List<Double> v) { v = v.findAll { it != null }.sort(); v ? (v.size() % 2 ? v[v.size().intdiv(2)] : (v[v.size().intdiv(2) - 1] + v[v.size().intdiv(2)]) / 2) : 0d }
    private static double percentile(List<Double> v, double p) { v = v.findAll { it != null }.sort(); v ? v[Math.min(v.size() - 1, (int) Math.floor(p * v.size()))] : 0d }
    private static String num(double v, int digits) { String.format(Locale.US, "%,.${digits}f", v) }
    private static String big(double v) { String.format(Locale.US, '%,d', Math.round(v)) }
    private static String pct(double v) { "${Math.round(v * 100)} %" }
    private static String gb(Double v) { v == null ? '-' : (v >= 10 ? "${Math.round(v)} GB" : (v >= 1 ? String.format(Locale.US, '%.1f GB', v) : "${Math.round(v * 1024)} MB")) }
    private static String hm(Double h) {
        if (h == null) return '-'
        long min = Math.round(h * 60)
        if (min < 1) return "${Math.round(h * 3600)} s"
        return min >= 60 ? "${min.intdiv(60)} h ${String.format('%02d', min % 60)} min" : "${min} min"
    }
    private static String fmtTime(def t) {
        if (t == null) return '-'
        try { return (t.respondsTo('toLocalDateTime') ? t.toLocalDateTime() : t).format(SHOW) } catch (Throwable ignored) { return t.toString() }
    }
    private static String oneLine(String s) { s.readLines().find { it.trim() }?.take(200) ?: '' }
}
