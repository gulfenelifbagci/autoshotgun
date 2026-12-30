/*
 * TRUBA queue choice for -profile truba (conf/truba.config calls this class).
 *
 * With --truba_queue debug (the default) every task first runs on debug, which starts at once but stops a job at 4 h.
 * When a task fails there, its job is checked:
 *   - SLURM's own record says the 4 h limit or the memory limit stopped it (the job log line
 *     "CANCELLED ... DUE TO TIME LIMIT" or an oom_kill line, or sacct's TIMEOUT / OUT_OF_MEMORY state),
 *     or the job ran for its whole time limit and was stopped with exit status 140:
 *       -> debug is not enough for this task. Each queue in --truba_long_queues is asked with `sbatch --test-only`
 *          when a job of the right shape (cores, memory per core, time) would start, and the task is sent again,
 *          once, to the queue that would start it first.
 *       -> exception: out of memory with a request that debug can still give (more cores x 2170 MB): it runs on
 *          debug again with twice the memory.
 *       -> exception: metaSPAdes, which continues from its checkpoint. If the attempt finished at least one more
 *          SPAdes stage (a new file in <work>/spades_checkpoints/<sample>/pipeline_state/), it is still progressing:
 *          it runs on debug again, from the checkpoint. Only an attempt that finished no new stage (one stage longer
 *          than 4 h, as BYH2's K55 in December 2026) sends it to a long queue.
 *   - anything else is an ordinary error: retried once on the same queue, as before.
 * Each step, decision and the evidence behind it goes to <outdir>/pipeline_info/truba_queue/ and to the report
 * <outdir>/pipeline_info/truba_queue_report.md (and .tsv), which is rewritten after each decision and at the end.
 *
 * With --truba_queue barbun|hamsi|orfoz every task runs on that queue, in the job shape the queue requires.
 *
 * Nothing here may stop a run: any error inside this class is logged and the task keeps its debug settings.
 */
import groovy.json.JsonOutput
import groovy.json.JsonSlurper
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import org.slf4j.Logger
import org.slf4j.LoggerFactory

class TrubaQueue {

    static final Logger log = LoggerFactory.getLogger('nextflow.TrubaQueue')

    // ---- TRUBA facts (checked December 2026) ----
    static final String DEBUG = 'debug'
    static final int    DEBUG_HOURS = 4
    static final int    DEBUG_MAX_CPUS = 56
    static final int    DEBUG_MEM_PER_CPU = 2170     // MB; debug runs on orfoz nodes
    static final int    LONG_MAX_HOURS = 72          // barbun, hamsi, orfoz: 3 days
    // time asked on a long queue after a debug time limit: at least MIN_LONG_HOURS, and at least TIME_FACTOR times
    // the work done on debug (hours x cores), converted to the new core count (barbun, 20 cores: 2 x 4 h x 56 / 20 = 22 h -> 24 h)
    static final int    MIN_LONG_HOURS = 24
    static final int    TIME_FACTOR = 2           // BYH2 (Dec 2026): debug 2 x 4 h, then 7.6 h on barbun from the checkpoint
    static final int    PROBE_TIMEOUT_MS = 60_000
    static final int    MAX_ATTEMPTS = 4             // = maxRetries 3 in conf/truba.config

    static final DateTimeFormatter ISO = DateTimeFormatter.ISO_LOCAL_DATE_TIME
    static final DateTimeFormatter SHOW = DateTimeFormatter.ofPattern('yyyy-MM-dd HH:mm')

    // per task and attempt: the settings in use (shared by the queue, cpus, memory, time and clusterOptions closures)
    private static final Map<String, Map> plans = [:]
    private static final Map<String, Map> states = [:]

    // ======================================================================================
    // Called from conf/truba.config
    // ======================================================================================

    static String queue(def task) {
        safe('queue', fixedOrDebugQueue()) { plan(task).queue as String }
    }

    static int cpus(def task, int debugCpus) {
        safe('cpus', debugCpus) { def p = plan(task); p.queue == DEBUG && !p.cpus ? debugCpus : (p.cpus as int) }
    }

    /**
     * @param debugMemory  the request on debug (null: the step asks for memory per node in clusterOptions instead)
     * @param longMemory   the request on a fixed long queue (--truba_queue barbun|hamsi|orfoz); default: debugMemory
     */
    static Object memory(def task, def debugMemory, def longMemory = null) {
        safe('memory', debugMemory) {
            def p = plan(task)
            if (p.queue == DEBUG && !p.memMb) return debugMemory
            // On debug a request above the cores' own allowance cannot go as --mem-per-cpu, which is what
            // Nextflow makes of this directive: it is asked for per node in clusterOptions below instead.
            if (p.queue == DEBUG && perNodeOnDebug(p)) return null
            if (p.memMb) return new nextflow.util.MemoryUnit("${p.memMb} MB")
            // fixed long queue: the step's own request, within what one job of this queue's shape can have
            long need = ((longMemory ?: debugMemory ?: new nextflow.util.MemoryUnit('2 GB')) as nextflow.util.MemoryUnit).toMega()
            Map shape = pickShape(p.queue as String, need) ?: shapes().findAll { it.queue == p.queue }.max { (it.cpus as int) * (it.maxMemPerCpu as int) }
            long most = (long) (shape.cpus as int) * (shape.maxMemPerCpu as int)
            return new nextflow.util.MemoryUnit("${Math.min(need, most)} MB")
        }
    }

    /** true when a debug plan asks for more memory than its cores' own allowance, so it must ask per node */
    private static boolean perNodeOnDebug(def p) {
        if (!p?.memMb) return false
        int c = (p.cpus ?: DEBUG_MAX_CPUS) as int
        return (p.memMb as long) > (long) c * DEBUG_MEM_PER_CPU
    }

    static Object time(def task) {
        safe('time', new nextflow.util.Duration("${DEBUG_HOURS}h")) {
            new nextflow.util.Duration("${plan(task).timeH ?: DEBUG_HOURS}h")
        }
    }

    static String clusterOptions(def task, String debugOptions) {
        safe('clusterOptions', debugOptions) {
            def p = plan(task)
            if (p.queue != DEBUG) return p.clusterOptions as String
            if (perNodeOnDebug(p)) return "--mem=${p.memMb}M".toString()
            return p.memMb ? null : debugOptions
        }
    }

    /**
     * errorStrategy: decides what happens after a failed attempt.
     * @param finalAction what to do when no retry is left ('FINISH', or 'IGNORE' for optional steps)
     */
    static String errorStrategy(def task, String finalAction = 'FINISH') {
        try {
            return decide(task, finalAction)
        } catch (Throwable e) {
            log.warn("TrubaQueue: could not check the failed task ${task.name} (${e.class.simpleName}: ${e.message}); ordinary retry rules used")
            return (task.attempt as int) == 1 ? 'RETRY' : finalAction
        }
    }

    /**
     * Called at the start of the run (main.nf): reads TRUBA's job limits (sacctmgr) and the jobs the user already has
     * (squeue), and warns when this run could reach the limit on submitted jobs. sbatch refuses a job above that limit,
     * which Nextflow counts as a failed task. Prints nothing when the limits cannot be read.
     */
    static void checkLimits() {
        String profile = nextflow.Global.session?.workflowMetadata?.profile ?: ''
        if (!profile.tokenize(',').contains('truba')) return
        try {
            int queueSize = (nextflow.Global.session?.config?.executor?.queueSize ?: 0) as int
            Integer maxSubmit = null
            Map q = run(['sacctmgr', '-n', '-P', 'show', 'qos', 'normal', 'format=Name,MaxSubmitPU'])
            def m = ((q.out ?: '') as String) =~ /(?m)^normal\|(\d+)/
            if (q.code == 0 && m.find()) maxSubmit = m.group(1) as int
            if (!maxSubmit || !queueSize) return
            String user = System.getenv('USER') ?: ''
            Map sq = run(['squeue', '-h', '-u', user, '-o', '%i'])
            int already = sq.code == 0 ? ((sq.out ?: '') as String).readLines().count { it.trim() } as int : 0
            int room = maxSubmit - already
            if (queueSize + 5 > room)
                log.warn("TRUBA allows ${maxSubmit} submitted jobs per user; you already have ${already} (squeue), and this run may submit up to ${queueSize} more. " +
                         "Jobs above the limit are refused and the run may stop: wait for other jobs to end, or run with -c a config that sets executor.queueSize = ${Math.max(1, room - 5)}.")
            else
                log.debug("TrubaQueue: submit limit ${maxSubmit}, already ${already}, queueSize ${queueSize}: fine")
        } catch (Throwable e) {
            log.debug("TrubaQueue: limits not checked (${e.message})")
        }
    }

    /** Called at the end of the run (main.nf): writes the report and prints a summary. */
    static void onComplete() {
        String profile = nextflow.Global.session?.workflowMetadata?.profile ?: ''
        if (!profile.tokenize(',').contains('truba') || !enabled() || !RunReport.realRun()) return
        try {
            def summary = writeReport()
            if (summary) log.info(summary)
        } catch (Throwable e) {
            log.warn("TrubaQueue: could not write the queue report (${e.class.simpleName}: ${e.message})")
        }
    }

    // ======================================================================================
    // Plans: the settings of one attempt
    // ======================================================================================

    private static synchronized Map plan(def task) {
        String key = taskKey(task)
        int attempt = task.attempt as int
        String memoKey = "${runName()}|${key}|${attempt}"
        if (plans.containsKey(memoKey)) return plans[memoKey]

        Map st = state(task)
        Map p = null
        // a plan made after the previous attempt of this run (errorStrategy)
        def saved = st.plans?.get("${runName()}#${attempt}".toString())
        if (saved) p = saved as Map
        // fixed long queue (--truba_queue barbun ...): that queue, in its shape, no probing
        if (!p && fixedQueue()) {
            p = fixedPlan(task, attempt)
        }
        // remembered: this task already proved debug too small earlier in this session (a -resume) -> skip debug
        if (!p && attempt == 1 && st.escalated && st.sessionId == sessionId() && st.lastEscalation) {
            Map last = st.lastEscalation as Map
            p = choose(st, last.verdict as String, last.needMemMb as long, last.needTimeH as int, (last.debugCpus ?: 56) as int,
                       last.fixedCpus as Integer)
            if (p) {
                p.remembered = true
                p.reason = "remembered: ${last.why}".toString()
                saveAttemptPlan(st, attempt, p)
                event(st, attempt, 'remembered', "debug skipped: an earlier run of this session proved debug too small (${last.why}); sent to ${p.queue}")
                log.warn("[${label(st)}] debug skipped (proved too small in an earlier run): ${describePlan(p)}")
            }
        }
        if (!p) p = [queue: DEBUG]
        plans[memoKey] = p
        return p
    }

    // (must not read task.cpus / task.memory: this runs inside those directives)
    private static Map fixedPlan(def task, int attempt) {
        String q = params().truba_queue as String
        Map shape = shapes().find { it.queue == q } ?: [queue: q, cpus: 56, maxMemPerCpu: 3400]
        int hours = Math.min(LONG_MAX_HOURS, 24 * attempt)
        return [queue: q, cpus: shape.cpus, timeH: hours, clusterOptions: shapeOptions(shape.cpus as int),
                reason: "--truba_queue ${q}".toString()]
    }

    // ======================================================================================
    // After a failed attempt
    // ======================================================================================

    private static synchronized String decide(def task, String finalAction) {
        Map st = state(task)
        int attempt = task.attempt as int
        Map cur = plan(task)
        Path wd = task.workDir as Path
        Map d = diagnose(task, wd, cur)
        Map rec = [run: runName(), attempt: attempt, queue: cur.queue, cpus: task.cpus, memory: task.memory?.toString(),
                   time: task.time?.toString(), exit: task.exitStatus, workDir: wd?.toString(), jobId: d.jobId,
                   elapsedH: d.elapsedH, verdict: d.verdict, evidence: d.evidence, when: now()]
        (st.attempts as List) << rec
        int maxAttempts = ((task.maxRetries ?: (MAX_ATTEMPTS - 1)) as int) + 1
        boolean retriesLeft = attempt < maxAttempts

        // metaSPAdes stopped by debug's time limit: still progressing (a new SPAdes stage finished)? then debug again
        if (d.verdict == 'TIMEOUT' && cur.queue == DEBUG && enabled() && st.process == 'METASPADES' && retriesLeft) {
            Map sp = spadesStages(st.tag as String)
            int before = (st.spadesStages ?: 0) as int
            if (sp.count < before) before = 0          // the checkpoint folder was started again (other reads, new run)
            rec.spadesStages = sp.count
            rec.spadesLast = sp.last
            // keep the last attempt for a long queue: at most maxAttempts - 2 attempts on debug in a row
            if (sp.count > before && attempt < maxAttempts - 1) {
                st.spadesStages = sp.count
                saveAttemptPlan(st, attempt + 1, null)
                String msg = "attempt ${attempt} on debug stopped by the time limit, but SPAdes finished ${sp.count - before} more stage(s) " +
                             "(now ${sp.count}, last: ${sp.last}): still progressing, attempt ${attempt + 1} continues on debug from the checkpoint"
                event(st, attempt, 'progress', msg)
                log.warn("[${label(st)}] ${msg}")
                writeReportQuietly()
                return 'RETRY'
            }
            (d.evidence as List) << (sp.count > before
                ? "SPAdes still progressing (${sp.count} stages), but debug attempts are used up".toString()
                : "SPAdes finished no new stage in this attempt (still ${sp.count}, last: ${sp.last ?: 'none'}): one stage takes longer than debug's 4 h".toString())
            st.spadesStages = sp.count
        }

        if (d.verdict in ['TIMEOUT', 'OOM'] && enabled() && retriesLeft) {
            long needMem = needMemoryMb(task, cur, d.verdict as String)
            int needTime = needHours(cur, d)
            String why = d.verdict == 'TIMEOUT' ? "time limit (${cur.timeH ?: DEBUG_HOURS} h) reached" : "out of memory with ${mb(currentMemoryMb(task, cur))}"
            Map next = null
            // out of memory on debug, but debug can give more: stay on debug (it starts at once)
            if (d.verdict == 'OOM' && cur.queue == DEBUG && needMem <= (long) DEBUG_MAX_CPUS * DEBUG_MEM_PER_CPU) {
                // The core count must not move when it is pinned: a step that produces results has to see the same
                // number of threads on every attempt, or it can give a different answer.  The memory is asked for
                // per node instead (--mem), which debug allows above cores x 2170 MB.
                Integer pin = fixedCpusOf(task)
                int c = pin != null ? pin : Math.max(task.cpus as int, Math.ceil(needMem / DEBUG_MEM_PER_CPU) as int)
                // The pinned cores are paid for either way, so their whole allowance is the floor; above it the
                // request goes per node.  Without this the next attempt would only be twice the last small one.
                long m = Math.max(needMem, (long) c * DEBUG_MEM_PER_CPU)
                next = [queue: DEBUG, cpus: c, memMb: m, timeH: DEBUG_HOURS,
                        reason: "out of memory on debug; debug can still give ${mb(m)}".toString()]
            } else if (!fixedQueue() || cur.queue != DEBUG) {
                next = choose(st, d.verdict as String, needMem, needTime, (cur.cpus ?: task.cpus ?: 1) as int, fixedCpusOf(task))
            }
            if (next) {
                if (cur.queue == DEBUG && next.queue != DEBUG) {
                    st.escalated = true
                    st.sessionId = sessionId()
                    st.lastEscalation = [verdict: d.verdict, needMemMb: needMem, needTimeH: needTime, debugCpus: task.cpus,
                                         fixedCpus: fixedCpusOf(task), why: why]
                }
                saveAttemptPlan(st, attempt + 1, next)
                String msg = "attempt ${attempt} on ${cur.queue} stopped by the ${d.verdict == 'TIMEOUT' ? 'time' : 'memory'} limit " +
                             "(${(d.evidence as List).join('; ')}); attempt ${attempt + 1}: ${describePlan(next)}"
                event(st, attempt, 'escalated', msg)
                log.warn("[${label(st)}] ${msg}")
                writeReportQuietly()
                return 'RETRY'
            }
            event(st, attempt, 'no_queue', "${why}, but no queue in --truba_long_queues can run it: ${candidatesText(st.lastCandidates as List)}")
            String pinned = fixedCpusOf(task) != null
                ? " The step is pinned to ${fixedCpusOf(task)} cores, so only a queue with a job shape of that many cores can be used;" +
                  " raise --assembly_cpus (metaSPAdes) or --pinned_cpus to a core count a queue offers, and assemble every sample of the study again with the new value."
                : ''
            log.warn("[${label(st)}] ${why}; no queue in --truba_long_queues can run it with ${mb(needMem)}: ${candidatesText(st.lastCandidates as List)}.${pinned} See ${reportPath()}")
            writeReportQuietly()
            return finalAction
        }

        if (d.verdict in ['TIMEOUT', 'OOM'] && cur.queue == DEBUG && !enabled()) {
            String msg = "debug was too small (${(d.evidence as List).join('; ')}); not sent to a long queue because --truba_escalate is false"
            event(st, attempt, 'not_escalated', msg)
            log.warn("[${label(st)}] ${msg}")
            writeReportQuietly()
            return finalAction
        }

        // an ordinary error: one more try on the same settings (e.g. a container start-up crash)
        int ordinary = (st.attempts as List).count { it.run == runName() && !(it.verdict in ['TIMEOUT', 'OOM']) } as int
        if (ordinary <= 1 && retriesLeft) {
            saveAttemptPlan(st, attempt + 1, cur.queue == DEBUG && !cur.memMb ? null : cur)
            event(st, attempt, 'retry', "exit ${task.exitStatus}: ${(d.evidence as List).join('; ')}; tried once more on ${cur.queue}")
            writeReportQuietly()
            return 'RETRY'
        }
        event(st, attempt, 'failed', "exit ${task.exitStatus}: ${(d.evidence as List).join('; ')}")
        writeReportQuietly()
        return finalAction
    }

    /** Finished metaSPAdes stages of a sample: files stage_<n>_<name> in its checkpoint folder (modules/local/metaspades.nf). */
    static Map spadesStages(String sample) {
        try {
            Path dir = Paths.get(workDirRoot(), 'spades_checkpoints', sample, 'pipeline_state')
            if (!Files.isDirectory(dir)) return [count: 0, last: null]
            List<String> names = dir.toFile().list().findAll { it ==~ /stage_\d+_.*/ }
            String last = names.max { (it =~ /stage_(\d+)_/).with { m -> m.find() ? m.group(1) as int : -1 } }
            return [count: names.size(), last: last]
        } catch (Throwable e) {
            return [count: 0, last: null]
        }
    }

    /** What stopped the job: evidence from SLURM's job log, sacct and the task files. */
    static Map diagnose(def task, Path wd, Map cur) {
        List<String> ev = []
        String verdict = 'OTHER'
        String joblog = readText(wd?.resolve('.command.log'))
        String jobId = null
        def m = (joblog =~ /JOB (\d+) ON \S+ CANCELLED AT \S+ DUE TO TIME LIMIT/)
        if (m.find()) { jobId = m.group(1); verdict = 'TIMEOUT'; ev << "SLURM log: job ${jobId} cancelled due to time limit".toString() }
        def o = (joblog =~ /(?i)(oom[_-]kill event[^\n]*StepId=(\d+)|Exceeded job memory limit|out[ _-]of[ _-]memory)/)
        if (verdict == 'OTHER' && o.find()) { verdict = 'OOM'; jobId = jobId ?: o.group(2); ev << 'SLURM log: out-of-memory kill'.toString() }
        if (!jobId) jobId = jobIdFromSacct(wd)

        Double elapsedH = null
        Double limitH = null
        if (jobId) {
            def acct = sacct(jobId)
            if (acct) {
                elapsedH = hours(acct.elapsed as String)
                limitH = hours(acct.limit as String)
                String state = acct.state as String
                if (state?.startsWith('TIMEOUT')) { if (verdict == 'OTHER') verdict = 'TIMEOUT'; ev << "sacct: state TIMEOUT, ran ${fmtH(elapsedH)} of ${fmtH(limitH)}".toString() }
                else if (state?.startsWith('OUT_OF_ME')) { if (verdict == 'OTHER') verdict = 'OOM'; ev << "sacct: state OUT_OF_MEMORY, ran ${fmtH(elapsedH)}".toString() }
                else ev << "sacct: state ${state}, ran ${fmtH(elapsedH)}".toString()
            }
        }
        if (elapsedH == null) elapsedH = elapsedFromFiles(wd)
        int exit = (task.exitStatus ?: 0) as int
        // no SLURM message and no sacct: a job stopped with 140 after running its whole time limit is a time limit too
        double limit = limitH ?: (cur.timeH ?: DEBUG_HOURS) as double
        if (verdict == 'OTHER' && exit == 140 && elapsedH != null && elapsedH >= 0.97 * limit) {
            verdict = 'TIMEOUT'
            ev << "exit 140 after ${fmtH(elapsedH)} of a ${fmtH(limit)} limit".toString()
        }
        if (verdict == 'OTHER') {
            if (exit in [137, 140]) ev << "exit ${exit}, but SLURM did not record a time or memory limit: treated as an ordinary error".toString()
            String err = lastLine(readText(wd?.resolve('.command.err')))
            if (err) ev << "last error line: ${err.take(160)}".toString()
            if (!ev) ev << "exit ${exit}".toString()
        }
        return [verdict: verdict, evidence: ev, jobId: jobId, elapsedH: elapsedH]
    }

    private static long needMemoryMb(def task, Map cur, String verdict) {
        long now = currentMemoryMb(task, cur)
        return verdict == 'OOM' ? now * 2 : now
    }

    /** ext.truba.fixed_cpus: the step's core count must stay the same on every queue (null: free to change) */
    private static Integer fixedCpusOf(def task) {
        try { return task?.ext?.truba?.fixed_cpus as Integer } catch (Exception ignored) { return null }
    }

    private static int needHours(Map cur, Map d) {
        int curH = (cur.timeH ?: DEBUG_HOURS) as int
        if (cur.queue != DEBUG) return Math.min(LONG_MAX_HOURS, curH * 2)     // a long queue was too short: double it
        return -1                                                              // from debug: depends on the new core count
    }

    /** Ask each long queue when a job of this shape would start; return the plan for the earliest one. */
    // (must not read task.cpus / task.memory: it can run inside those directives)
    private static Map choose(Map st, String verdict, long needMemMb, int needTimeH, int debugCpus, Integer fixedCpus = null) {
        double usedH = (st.attempts as List)?.findAll { it.queue == DEBUG }?.collect { (it.elapsedH ?: DEBUG_HOURS) as double }?.max() ?: DEBUG_HOURS
        List cands = []
        for (String q : longQueues()) {
            Map shape = pickShape(q, needMemMb, fixedCpus)
            long ask = needMemMb
            // The memory a failed attempt needs is only an estimate: twice what it had.  With the cores pinned the
            // estimate can land above everything this queue can give at that count, and then the step would be
            // given up on without ever asking for the most it could have.  So ask for that most, once: it is more
            // than the attempt that failed had, and if it is still not enough the next round reports it honestly.
            if (!shape && fixedCpus != null) {
                Map biggest = shapes().findAll { it.queue == q && (it.cpus as int) == fixedCpus }
                                      .max { (long) (it.cpus as int) * (it.maxMemPerCpu as int) }
                long most = biggest ? (long) (biggest.cpus as int) * (biggest.maxMemPerCpu as int) : 0L
                if (most > (long) (needMemMb / 2)) { shape = biggest; ask = most }
            }
            if (!shape) {
                String why = fixedCpus != null && pickShape(q, needMemMb) != null
                    ? "does not fit at ${fixedCpus} cores: ${q} has no ${fixedCpus}-core job shape with ${mb(needMemMb)}".toString()
                    : "does not fit: ${mb(needMemMb)} is more than a ${q} job can have".toString()
                cands << [queue: q, error: why]
                continue
            }
            int c = shape.cpus as int
            int memPerCpu = Math.max(1, Math.ceil(ask / c) as int)
            int h = needTimeH > 0 ? needTimeH
                  : Math.min(LONG_MAX_HOURS, Math.max(MIN_LONG_HOURS, Math.ceil(TIME_FACTOR * usedH * debugCpus / c) as int))
            Map cand = [queue: q, cpus: c, memPerCpu: memPerCpu, memMb: (long) memPerCpu * c, timeH: h]
            Map probe = testOnly(q, c, memPerCpu, h)
            cand.putAll(probe)
            cands << cand
        }
        st.lastCandidates = cands
        def withStart = cands.findAll { it.start }
        Map best = withStart ? withStart.min { LocalDateTime.parse(it.start as String) } : null
        if (!best) best = cands.find { it.cpus && !it.rejected }       // sbatch gave no estimate: first queue that fits
        if (!best) return null
        warnIfTrimmed(best)
        String why = verdict == 'TIMEOUT' ? 'debug time limit' : 'memory'
        return [queue: best.queue, cpus: best.cpus, memMb: best.memMb, timeH: best.timeH,
                clusterOptions: shapeOptions(best.cpus as int), estimate: best.start, candidates: cands,
                reason: (best.start ? "earliest estimated start (${why})" : "no start estimate from SLURM; first queue that fits (${why})").toString(),
                chosenAt: now()]
    }

    /** `sbatch --test-only` for one queue and shape: estimated start, or the reason SLURM refused it. */
    static Map testOnly(String q, int cpus, int memPerCpu, int hours) {
        List<String> cmd = ['sbatch', '--test-only', '-D', workDirRoot(), '-J', 'autoshotgun_queue_probe', '-p', q,
                            '-N', '1', "--ntasks-per-node=${cpus}".toString(), '--cpus-per-task=1',
                            "--mem-per-cpu=${memPerCpu}M".toString(), '-t', "${hours}:00:00".toString(), '--wrap', 'true']
        Map r = run(cmd)
        String out = r.out as String
        def m = (out =~ /to start at (\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)/)
        if (m.find()) return [start: m.group(1)]
        String msg = out.readLines().findAll { it.trim() }.collect { it.replaceFirst(/^sbatch: (error: )?/, '') }.join(' / ')
        if (r.code == null) return [error: "no estimate: sbatch could not be run (${msg ?: 'no output'})".toString()]
        // SLURM refused this job shape: the queue cannot be used. Any other answer: usable, but no estimate.
        if (msg =~ /(?i)submission failed|violates|invalid|not available|kuyrug|scratch/)
            return [rejected: true, error: "refused: ${msg}".toString()]
        return [error: "no estimate: ${msg ?: "sbatch --test-only exit ${r.code}"}".toString()]
    }

    // ======================================================================================
    // Report
    // ======================================================================================

    static synchronized String writeReport() {
        Path dir = baseDir()
        Files.createDirectories(dir)
        List<Map> all = loadStates()
        List<Map> trace = readTrace()

        // final status per task from the trace (the last attempt Nextflow recorded)
        Map<String, Map> lastTrace = [:]
        trace.each { r ->
            if (r.tag == '-') r.tag = ''
            String k = "${shortName(r.process ?: r.name)}__${r.tag ?: ''}".toString()
            Map prev = lastTrace[k]
            if (!prev || ((r.attempt ?: '1') as int) >= ((prev.attempt ?: '1') as int)) lastTrace[k] = r
        }
        Map<String, Map> byKey = all.collectEntries { ["${it.process}__${it.tag ?: ''}".toString(), it] }

        // one row per task
        List<Map> rows = []
        Set keys = new LinkedHashSet(lastTrace.keySet() + byKey.keySet())
        keys.each { k ->
            Map t = lastTrace[k]
            Map st = byKey[k]
            String process = st?.process ?: shortName(t.process ?: t.name)
            String tag = st?.tag ?: t?.tag
            boolean escalated = st?.escalated as boolean
            boolean failedOnDebug = st && (st.attempts as List).any { it.queue == DEBUG && it.verdict in ['TIMEOUT', 'OOM'] }
            boolean progressed = st && (st.events as List).any { it.kind == 'progress' }
            String finalQueue = t?.queue ?: (st ? lastPlannedQueue(st) : null)
            String status = t?.status ?: (st ? 'SUBMITTED' : '')
            // a later attempt was planned in this run but has not finished: it is the one that counts
            Map lp = st ? lastPlan(st) : null
            if (lp && (!t || (lp.attempt as int) > ((t.attempt ?: '1') as int))) {
                finalQueue = lp.queue as String
                status = 'SUBMITTED'
            }
            String verdict = !st && finalQueue == DEBUG ? 'debug enough'
                    : escalated ? 'debug not enough'
                    : progressed ? 'debug enough (continued from checkpoint)'
                    : failedOnDebug ? 'debug enough after more memory'
                    : finalQueue == DEBUG ? 'debug enough'
                    : (finalQueue ? "ran on ${finalQueue}" : '')
            rows << [sample: sampleOf(tag), process: process, tag: tag ?: '', verdict: verdict, finalQueue: finalQueue ?: '',
                     status: status, attempts: (t?.attempt ?: (st ? (st.attempts as List).size() + 1 : 1)).toString(),
                     state: st, trace: t]
        }
        rows.sort { a, b -> a.sample <=> b.sample ?: a.process <=> b.process ?: a.tag <=> b.tag }

        Files.write(dir.resolve('../truba_queue_report.tsv').normalize(), tsv(rows).getBytes('UTF-8'))
        Files.write(reportPath(), markdown(rows).getBytes('UTF-8'))

        def esc = rows.findAll { it.verdict == 'debug not enough' }
        if (!rows) return null
        return "TRUBA queues: ${rows.count { it.verdict.startsWith('debug enough') }} tasks fitted on debug, " +
               "${esc.size()} needed a longer queue${esc ? ' (' + esc.collect { "${it.process} ${it.tag} -> ${it.finalQueue}" }.join(', ') + ')' : ''}. " +
               "Report: ${reportPath()}"
    }

    private static String markdown(List<Map> rows) {
        StringBuilder s = new StringBuilder()
        String q = fixedQueue() ? "every task on `${params().truba_queue}`" : "first attempt on `debug`; when SLURM shows debug was too small: the queue with the earliest estimated start among `${longQueues().join(', ')}`"
        s << "# TRUBA queue report\n\n"
        s << "Run `${runName()}` (session `${sessionId()}`), written ${LocalDateTime.now().format(SHOW)}.  \n"
        s << "Queue rule: ${q}.\n\n"

        // ---- per sample ----
        s << "## Per sample\n\n"
        s << "| sample | tasks fitted on debug | needed a longer queue | other failures |\n|---|---|---|---|\n"
        rows.groupBy { it.sample }.each { sample, rs ->
            def fit = rs.findAll { it.verdict.startsWith('debug enough') }
            def esc = rs.findAll { it.verdict == 'debug not enough' }
            def bad = rs.findAll { it.status in ['FAILED', 'ABORTED'] && it.verdict != 'debug not enough' }
            s << "| ${sample} | ${fit.size()} | ${esc ? esc.collect { "${it.process} → **${it.finalQueue}** (${statusText(it)})" }.join('<br>') : '–'} | " +
                 "${bad ? bad.collect { "${it.process} (${it.status})" }.join('<br>') : '–'} |\n"
        }
        s << "\n"

        // ---- details of each task that left debug ----
        def esc = rows.findAll { it.state && ((it.state.attempts as List) || it.state.plans) && it.verdict != 'debug enough' }
        if (esc) {
            s << "## Tasks that did not fit on debug\n\n"
            esc.each { r ->
                Map st = r.state as Map
                s << "### ${r.sample} · ${r.process}${r.tag && r.tag != r.sample ? " (${r.tag})" : ''}\n\n"
                (st.attempts as List).each { a ->
                    s << "- **Attempt ${a.attempt}** on `${a.queue}` (${a.cpus} cores, ${a.memory ?: '-'}, ${a.time ?: '-'})" +
                         "${a.jobId ? ", job ${a.jobId}" : ''}: ${verdictText(a.verdict as String)}" +
                         "${a.elapsedH != null ? " after ${fmtH(a.elapsedH as double)}" : ''}.  \n"
                    s << "  Evidence: ${(a.evidence as List).join('; ')}\n"
                    Map nextPlan = (st.plans as Map)?.get("${a.run}#${(a.attempt as int) + 1}".toString()) as Map
                    if (nextPlan?.candidates) {
                        s << "  Queues compared (`sbatch --test-only`, estimated start):\n"
                        (nextPlan.candidates as List).each { c ->
                            String est = c.start ? LocalDateTime.parse(c.start as String).format(SHOW) : "– ${c.error}"
                            String shape = c.cpus ? "${c.cpus} cores × ${c.memPerCpu} MB, ${c.timeH} h" : ''
                            s << "  - `${c.queue}` ${shape}: ${est}${c.queue == nextPlan.queue ? ' ← chosen' : ''}\n"
                        }
                    }
                    if (nextPlan) s << "  Next: ${describePlan(nextPlan)}\n"
                }
                (st.events as List).findAll { it.kind == 'progress' }.each { e -> s << "- ${e.message}.\n" }
                (st.events as List).findAll { it.kind == 'remembered' }.each { e ->
                    s << "- **Run ${e.run}**: ${e.message}\n"
                    Map rp = (st.plans as Map)?.get("${e.run}#${e.attempt}".toString()) as Map
                    (rp?.candidates as List)?.each { c ->
                        String est = c.start ? LocalDateTime.parse(c.start as String).format(SHOW) : "– ${c.error}"
                        s << "  - `${c.queue}`${c.cpus ? " ${c.cpus} cores × ${c.memPerCpu} MB, ${c.timeH} h" : ''}: ${est}${c.queue == rp.queue ? ' ← chosen' : ''}\n"
                    }
                }
                Map t = r.status == 'SUBMITTED' ? null : r.trace as Map
                if (t) {
                    String wait = waitText(t)
                    s << "- **Final**: ${t.status} on `${t.queue}` (attempt ${t.attempt}${t.native_id ? ", job ${t.native_id}" : ''})" +
                         "${wait ? ", waited ${wait} in the queue" : ''}${t.realtime && t.realtime != '-' ? ", ran ${t.realtime}" : ''}.\n"
                } else {
                    s << "- **Now**: sent to `${lastPlannedQueue(st)}`, not finished yet.\n"
                }
                s << "\n"
            }
        }

        // ---- every task ----
        s << "## All tasks\n\n| sample | step | tag | queue | attempts | result | debug |\n|---|---|---|---|---|---|---|\n"
        rows.each { r -> s << "| ${r.sample} | ${r.process} | ${r.tag} | ${r.finalQueue} | ${r.attempts} | ${r.status} | ${r.verdict} |\n" }
        s << "\nNotes: SLURM's start estimates assume every running job uses its whole time limit, so jobs usually start earlier. " +
             "Changing queues does not change Nextflow's task cache: `-resume` keeps finished steps. " +
             "Details of each decision: `pipeline_info/truba_queue/`.\n"
        return s.toString()
    }

    private static String tsv(List<Map> rows) {
        List<String> head = ['sample', 'step', 'tag', 'debug', 'final_queue', 'result', 'attempts', 'debug_evidence',
                             'queues_compared', 'job_id', 'submitted', 'started', 'realtime']
        StringBuilder s = new StringBuilder(head.join('\t') + '\n')
        rows.each { r ->
            Map st = r.state as Map
            Map t = r.trace as Map ?: [:]
            def evid = st ? (st.attempts as List).findAll { it.verdict in ['TIMEOUT', 'OOM'] }.collect { "attempt ${it.attempt} ${it.queue}: ${(it.evidence as List).join('; ')}" }.join(' | ') : ''
            def comp = st ? (st.plans as Map)?.values()?.findAll { it?.candidates }?.collect { p -> (p.candidates as List).collect { c -> "${c.queue}=${c.start ?: c.error}" }.join(',') }?.join(' | ') : ''
            s << [r.sample, r.process, r.tag, r.verdict, r.finalQueue, r.status, r.attempts, evid ?: '', comp ?: '',
                  t.native_id ?: '', t.submit ?: '', t.start ?: '', t.realtime ?: ''].collect { it.toString().replace('\t', ' ') }.join('\t') + '\n'
        }
        return s.toString()
    }

    private static void writeReportQuietly() {
        try { writeReport() } catch (Throwable e) { log.debug("TrubaQueue report: ${e.message}") }
    }

    // ======================================================================================
    // State on disk: <outdir>/pipeline_info/truba_queue/<step>__<tag>.json
    // ======================================================================================

    private static Map state(def task) {
        String key = taskKey(task)
        if (states.containsKey(key)) return states[key]
        Path f = baseDir().resolve(safeName(key) + '.json')
        Map st = Files.exists(f) ? (new JsonSlurper().parse(f.toFile()) as Map) : [:]
        st.process = shortName(task.process as String)
        st.tag = task.tag?.toString()
        st.attempts = st.attempts ?: []
        st.plans = st.plans ?: [:]
        st.events = st.events ?: []
        states[key] = st
        return st
    }

    private static void saveAttemptPlan(Map st, int attempt, Map p) {
        String k = "${runName()}#${attempt}".toString()
        if (p) (st.plans as Map)[k] = p
        plans.remove("${runName()}|${st.process}__${st.tag ?: ''}|${attempt}".toString())
        persist(st)
    }

    private static void event(Map st, int attempt, String kind, String message) {
        (st.events as List) << [run: runName(), attempt: attempt, kind: kind, message: message, when: now()]
        persist(st)
        try {
            Path f = baseDir().resolve('events.tsv')
            if (!Files.exists(f)) Files.write(f, "time\trun\tstep\ttag\tattempt\tevent\tmessage\n".getBytes('UTF-8'))
            f.toFile() << [now(), runName(), st.process, st.tag ?: '', attempt, kind, message].join('\t') + '\n'
        } catch (Throwable ignored) { }
    }

    private static void persist(Map st) {
        Path dir = baseDir()
        Files.createDirectories(dir)
        Path f = dir.resolve(safeName("${st.process}__${st.tag ?: ''}") + '.json')
        Files.write(f, JsonOutput.prettyPrint(JsonOutput.toJson(st)).getBytes('UTF-8'))
    }

    private static List<Map> loadStates() {
        Path dir = baseDir()
        if (!Files.isDirectory(dir)) return []
        List<Map> out = []
        dir.toFile().eachFileMatch(~/.*\.json/) { f ->
            try { out << (new JsonSlurper().parse(f) as Map) } catch (Throwable ignored) { }
        }
        // states changed in this run but not yet written
        states.values().each { s -> out.removeAll { it.process == s.process && it.tag == s.tag }; out << s }
        return out
    }

    private static List<Map> readTrace() {
        // the trace file this run writes (trace.file in nextflow.config), else the usual place
        def cfg = nextflow.Global.session?.config?.trace?.file
        Path f = (cfg ? Paths.get(cfg as String) : Paths.get(params().outdir as String, 'pipeline_info', 'trace.tsv')).toAbsolutePath()
        if (!Files.exists(f)) return []
        List<String> lines = f.readLines('UTF-8')
        if (lines.size() < 2) return []
        List<String> head = lines[0].split('\t') as List
        return lines.drop(1).findAll { it.trim() }.collect { l ->
            List<String> v = l.split('\t', -1) as List
            Map m = [:]
            head.eachWithIndex { h, i -> m[h] = i < v.size() ? v[i] : '' }
            m
        }
    }

    // ======================================================================================
    // SLURM helpers
    // ======================================================================================

    private static Map sacct(String jobId) {
        Map r = run(['sacct', '-j', jobId, '-n', '-X', '-P', '-o', 'JobID,State,Elapsed,Timelimit,ReqMem,ExitCode,Partition,AllocCPUS'])
        String line = (r.out as String)?.readLines()?.find { it.startsWith(jobId) }
        if (!line) return null
        def v = line.split('\\|', -1)
        return [state: v[1], elapsed: v[2], limit: v[3], reqMem: v[4], exitCode: v[5], partition: v[6], cpus: v[7]]
    }

    private static String jobIdFromSacct(Path wd) {
        // the job name Nextflow used is in .command.run (#SBATCH -J ...)
        String script = readText(wd?.resolve('.command.run'))
        def m = (script =~ /#SBATCH -J (\S+)/)
        if (!m.find()) return null
        Map r = run(['sacct', '-n', '-X', '-P', '--name', m.group(1), '-S', 'now-7days', '-o', 'JobID,WorkDir'])
        List<String> lines = ((r.out as String) ?: '').readLines().findAll { it ==~ /^\d+\|.*/ }
        String line = lines.find { it.endsWith('|' + wd.toString()) } ?: (lines ? lines.last() : null)
        return line ? line.split('\\|')[0] : null
    }

    private static Map run(List<String> cmd) {
        try {
            Process p = new ProcessBuilder(cmd).redirectErrorStream(true).start()
            StringBuilder out = new StringBuilder()
            Thread t = Thread.start { out << p.inputStream.getText('UTF-8') }
            boolean done = p.waitFor(PROBE_TIMEOUT_MS, java.util.concurrent.TimeUnit.MILLISECONDS)
            if (!done) { p.destroyForcibly(); return [code: -1, out: "timed out after ${PROBE_TIMEOUT_MS / 1000} s".toString()] }
            t.join(5000)
            return [code: p.exitValue(), out: out.toString()]
        } catch (IOException e) {
            return [code: null, out: e.message]
        }
    }

    // ======================================================================================
    // Shapes and small helpers
    // ======================================================================================

    /** --truba_queue_shapes: queue:cores:max MB per core, tried in this order (smallest that fits first) */
    static List<Map> shapes() {
        String s = (params().truba_queue_shapes ?: 'barbun:20:9500,hamsi:56:3400,orfoz:56:2170,orfoz:112:2170') as String
        return s.split(',').collect { it.trim() }.findAll { it }.collect {
            def v = it.split(':')
            [queue: v[0], cpus: v[1] as int, maxMemPerCpu: v[2] as int]
        }
    }

    /**
     * @param fixedCpus  when a step pins its core count (ext.truba.fixed_cpus), only a shape with exactly that many
     *                   cores may be used: the core count must not change when the step moves to a long queue,
     *                   because for metaSPAdes and CheckM2 a different core count gives a different result.
     */
    private static Map pickShape(String q, long needMb, Integer fixedCpus = null) {
        return shapes().findAll { it.queue == q && (fixedCpus == null || (it.cpus as int) == fixedCpus) }
                       .find { (long) (it.cpus as int) * (it.maxMemPerCpu as int) >= needMb }
    }

    // --max_cpus / --max_memory / --max_time below the long-queue request would trim it without an error
    private static void warnIfTrimmed(Map c) {
        try {
            def p = params()
            List<String> low = []
            if (p.max_cpus && (p.max_cpus as int) < (c.cpus as int)) low << "--max_cpus ${p.max_cpus}".toString()
            if (p.max_memory && new nextflow.util.MemoryUnit(p.max_memory as String).toMega() < (c.memMb as long)) low << "--max_memory ${p.max_memory}".toString()
            if (p.max_time && new nextflow.util.Duration(p.max_time as String).toHours() < (c.timeH as int)) low << "--max_time ${p.max_time}".toString()
            if (low) log.warn("TrubaQueue: ${low.join(', ')} is below the ${c.queue} request (${c.cpus} cores, ${mb(c.memMb as long)}, ${c.timeH} h) and will cut it; leave these unset with -profile truba")
        } catch (Throwable ignored) { }
    }

    private static String shapeOptions(int cpus) { "-N 1 --ntasks-per-node=${cpus} --cpus-per-task=1".toString() }

    private static long currentMemoryMb(def task, Map cur) {
        if (cur?.memMb) return cur.memMb as long
        return debugMemoryMb(task)
    }

    private static long debugMemoryMb(def task) {
        if (task.memory) return (task.memory as nextflow.util.MemoryUnit).toMega()
        def m = ((task.clusterOptions ?: '') as String) =~ /--mem[= ](\d+)([KMGT]?)/
        if (m.find()) return (m.group(1) as long) * ([K: 1 / 1024, M: 1, G: 1024, T: 1024 * 1024, '': 1][m.group(2)] as double) as long
        return 2048
    }

    private static List<String> longQueues() {
        if (fixedQueue()) return [params().truba_queue as String]
        return ((params().truba_long_queues ?: 'barbun,orfoz,hamsi') as String).split(',').collect { it.trim() }.findAll { it }
    }

    private static boolean enabled() { params().truba_queue != null && !(params().truba_escalate?.toString()?.toLowerCase() in ['false', 'no', '0']) }
    private static boolean fixedQueue() { params().truba_queue && params().truba_queue != DEBUG }
    private static String fixedOrDebugQueue() { (params().truba_queue ?: DEBUG) as String }
    private static Map params() { nextflow.Global.session?.params ?: [:] }
    private static String runName() { nextflow.Global.session?.runName ?: 'run' }
    private static String sessionId() { nextflow.Global.session?.uniqueId?.toString() ?: '' }
    private static String workDirRoot() { (nextflow.Global.session?.workDir ?: Paths.get('.')).toAbsolutePath().toString() }
    private static Path baseDir() { Paths.get(params().outdir as String ?: 'results', 'pipeline_info', 'truba_queue').toAbsolutePath() }
    static Path reportPath() { baseDir().resolve('../truba_queue_report.md').normalize() }
    private static String taskKey(def task) { "${shortName(task.process as String)}__${task.tag ?: ''}".toString() }
    private static String shortName(String p) { p ? p.tokenize(':')[-1].replaceAll(/ \(.*\)$/, '') : '' }
    private static String safeName(String s) { s.replaceAll(/[^A-Za-z0-9_.-]/, '_') }
    // the sample of a task from its tag: "A", "A:raw" (FastQC), "A<-B" (reads of B on the assembly of A);
    // a file name (MINIMAP2_INDEX "host.fa") or no tag: a step for all samples
    private static String sampleOf(String tag) {
        String t = tag ? tag.tokenize(':')[0].split('<-')[0].trim() : ''
        return (!t || t =~ /\.(fa|fasta|fna|gz|mmi)$/) ? '(all samples)' : t
    }
    private static String label(Map st) { "${st.process}${st.tag ? ' ' + st.tag : ''}" }
    private static String now() { LocalDateTime.now().truncatedTo(ChronoUnit.SECONDS).format(ISO) }
    private static String mb(long m) { m >= 1024 ? "${Math.round(m / 102.4) / 10} GB" : "${m} MB" }

    private static String describePlan(Map p) {
        if (!p) return 'same settings'
        String est = p.estimate ? ", estimated start ${LocalDateTime.parse(p.estimate as String).format(SHOW)}" : ''
        return "${p.queue}, ${p.cpus ?: ''} cores, ${p.memMb ? mb(p.memMb as long) : ''}, ${p.timeH ?: DEBUG_HOURS} h${est} (${p.reason})"
    }

    /** the plan of the highest attempt made in this run: [attempt, queue] */
    private static Map lastPlan(Map st) {
        def mine = (st.plans as Map)?.findAll { k, v -> (k as String).startsWith(runName() + '#') }
        if (!mine) return null
        def k = mine.keySet().max { (it as String).tokenize('#')[-1] as int }
        return [attempt: (k as String).tokenize('#')[-1] as int, queue: (mine[k] as Map)?.queue]
    }

    private static String lastPlannedQueue(Map st) { lastPlan(st)?.queue ?: DEBUG }

    private static String candidatesText(List c) {
        c ? c.collect { "${it.queue}: ${it.start ?: it.error}" }.join('; ') : 'no queues'
    }

    private static String verdictText(String v) {
        [TIMEOUT: 'stopped by the time limit', OOM: 'stopped by the memory limit', OTHER: 'failed (not a queue limit)'][v] ?: v
    }

    private static String statusText(Map r) { r.status ?: 'not finished' }

    private static String waitText(Map t) {
        try {
            if (!t.submit || !t.start || t.submit == '-' || t.start == '-') return null
            def f = DateTimeFormatter.ofPattern('yyyy-MM-dd HH:mm:ss.SSS')
            long min = ChronoUnit.MINUTES.between(LocalDateTime.parse(t.submit as String, f), LocalDateTime.parse(t.start as String, f))
            return min >= 60 ? "${min.intdiv(60)} h ${min % 60} min" : "${min} min"
        } catch (Throwable ignored) { return null }
    }

    private static Double hours(String hms) {
        if (!hms || hms in ['UNLIMITED', 'Partition_Limit', 'INVALID']) return null
        int days = 0
        String t = hms
        if (t.contains('-')) { days = t.split('-')[0] as int; t = t.split('-')[1] }
        def p = t.split(':').collect { it as double }
        double h = p.size() == 3 ? p[0] + p[1] / 60 + p[2] / 3600 : (p.size() == 2 ? p[0] / 60 + p[1] / 3600 : p[0] / 60)
        return days * 24 + h
    }

    private static Double elapsedFromFiles(Path wd) {
        try {
            Path b = wd.resolve('.command.begin'), e = wd.resolve('.exitcode')
            if (!Files.exists(b) || !Files.exists(e)) return null
            return (Files.getLastModifiedTime(e).toMillis() - Files.getLastModifiedTime(b).toMillis()) / 3_600_000d
        } catch (Throwable ignored) { return null }
    }

    private static String fmtH(Double h) {
        if (h == null) return '?'
        int min = Math.round(h * 60) as int
        return "${min.intdiv(60)} h ${String.format('%02d', min % 60)} min"
    }

    private static String readText(Path p) {
        try { return p && Files.exists(p) ? new String(Files.readAllBytes(p), 'UTF-8') : '' } catch (Throwable ignored) { return '' }
    }

    private static String lastLine(String s) { s?.readLines()?.findAll { it.trim() }?.with { it ? it.last() : null } }

    private static <T> T safe(String what, T fallback, Closure<T> body) {
        try {
            return body.call()
        } catch (Throwable e) {
            log.warn("TrubaQueue: ${what} could not be set (${e.class.simpleName}: ${e.message}); debug settings used")
            return fallback
        }
    }
}
