# Changelog

## Unreleased

### The same data now give the same answer on another machine

Two runs of the same samples on two computers gave different MAG counts. Nothing was broken: several tools return a
different result when they are given a different number of cores, and nothing recorded which machine had done what.
These changes remove the causes the pipeline can control and record the rest.

- **`--assembly_cpus` (20) and `--pinned_cpus` (20).** The steps whose result depends on the core count no longer take
  it from the machine. metaSPAdes and MEGAHIT use `--assembly_cpus`; CheckM2, IQ-TREE, dbCAN, the CARD search, CoverM,
  DAS Tool and eggNOG-mapper use `--pinned_cpus`; dRep gets 8 (it kept 1.5 busy). Measured cost on the 14-sample run:
  about 1.3 h, against a wall-clock gain on TRUBA, where 20-core assemblies fit 11 at a time in the 224-core allowance
  instead of 4. SPAdes is documented to be non-deterministic across thread counts; CheckM2 decides the HQ/MQ tier.
- **The pin survives a queue change on TRUBA.** `ext.truba.fixed_cpus` lets only a queue whose job shape has exactly
  that many cores be used (barbun is 20). If no queue can hold the memory at the pinned core count, the run stops and
  says which parameter to raise, instead of quietly assembling at another core count.
- **metaSPAdes checkpoints now record the core count.** A stopped assembly continued at a different `-t` produced an
  assembly that was neither; it now starts again instead.
- **`LC_ALL=C` for every task.** The cluster's language setting reaches the containers and decides how the shell
  expands file lists and how `sort` breaks ties. TRUBA's Turkish locale had already broken two steps.
- **Table merges take their inputs in sample order.** `collect()` hands files over in the order tasks finish, so the
  columns of the merged MetaPhlAn and HUMAnN tables used to move between runs.
- **Database versions are recorded.** Every step that reads a database writes its version into `software_versions.yml`
  (`bin/db_version.sh`). A run with another GTDB or CARD release gives other taxonomy and other resistance genes, and
  until now nothing said so.
- **`run_info/` records the machine**: host, cores, `max_cpus`/`max_memory`, the pins, and whether the tools came from
  a container or from conda.
- **A conda profile now warns**, because conda names versions but does not pin builds. So does an unset `--max_cpus`.

### Fixed on TRUBA

- **Per-step settings in `conf/truba.config` were being ignored.** Nextflow gives a selector that matches a process's
  full name (`AUTOSHOTGUN:ASSEMBLY:METASPADES`) priority over one that matches its short name alone, whatever the
  order they are written in. Every process here sits in a subworkflow, so the file's catch-all `withName: '.*'` quietly
  beat the blocks written for single steps. metaSPAdes therefore ran with 3 retries instead of the 8 its comment
  promised (it left debug while it was still progressing), and its `--mem=120G` on debug never reached SLURM, nor did
  GTDB-Tk's `--mem=170G` or CoverM's. The five blocks that set the same directives as the catch-all are now written
  `withName: '(.*:)?NAME'`, and a comment in the file says why. Found by the queue test suite, not on the cluster.
- **A step whose cores are pinned no longer gets more cores when it runs out of memory.** The retry used to double the
  core count, because on debug memory comes per core; that moved a pinned step off its core count and so could change
  its result. It now keeps the cores and asks for the memory per node (`--mem`), which the debug queue allows.
- **The memory asked for per step was measured, not guessed.** From the 14-sample run: dbCAN 48 GB -> 20 GB (peak
  9.7 GB), the CARD search 32 -> 8 (1.0 GB), IQ-TREE 40 -> 8 (0.8 GB), DAS Tool 32 -> 8 (2.5 GB), dRep 16 -> 8
  (0.3 GB). CoverM peaked at 43.8 GB, which is above what 20 cores can be given per core, so it asks per node.
  At the 20-core pin the old numbers were above what the debug queue can give, and those jobs were refused outright.
- **When no queue can hold the estimated memory at the pinned core count**, the step now asks for the most that core
  count can have on the roomiest queue before giving up. The estimate is only twice what the failed attempt had, so it
  could otherwise overshoot every queue and abandon a step that would have fitted.

### The best CARD hit is now chosen by a written rule

**Changes results.** `card_hits.tsv` will differ from earlier runs: better hits are found, and fragment matches are
dropped.

- `--max-target-seqs 1` does not return the best hit. DIAMOND applies the limit during the search, ranking candidates
  by their ungapped extension score, so the best alignment can be thrown away before it is computed; the manual gives
  no guarantee of consistency and says the top hit can change with this setting.
- The search now runs at DIAMOND's own default of 25 targets, and the pipeline picks the hit: highest bit score, then
  lowest e-value, then first accession. The first is the standard definition; the second separates hits whose bit
  scores only look equal at one decimal; the third breaks a real tie the same way every time.
- **`--card_query_cover` (70)** is new: a hit must cover at least this much of the protein. A 38 aa alignment to a
  500 aa protein was being reported as a resistance gene.
- `--block-size` and `--algo` are fixed, because DIAMOND documents that results differ between their settings.
- This applies to the CARD search, the one place the pipeline calls DIAMOND itself. dbCAN, eggNOG-mapper and DAS Tool
  call it inside their own programs and are not affected.

### Documentation

- README: a section on what makes a run reproducible and what is left to the user; why the binning cut-off is 2000 bp,
  with the thresholds the three binners use; when MEGAHIT is the better assembler.
- `docs/methods.md`: the best-hit rule and the coverage threshold, with the reasons.
- `docs/usage.md`: use a container profile for runs you will compare; English-only file names.

### Preprocessing reworked: fastp, PhiX removal, two FastQC runs

**Breaking:** the default trimmer changed, so every step after trimming has a new task hash. A study started
before this change does not continue with `-resume`; it starts over. Use `--trimmer trimmomatic` to repeat a
study exactly as it was run before.

- `--trimmer fastp|trimmomatic`, default `fastp`. fastp reads the adapter off the overlap of the two reads instead of being handed a file, and it trims the poly-G tails two-colour chemistry (NovaSeq, NextSeq) writes. Trimmomatic stays available unchanged.
  - Why the default moved: `NexteraPE-PE.fa`, the old default adapter file, holds the Nextera transposase sequences only. `docs/methods.md` claimed it also held the TruSeq adapters; it does not. A TruSeq-prepared library trimmed with it kept its adapters, with no error anywhere. The claim is corrected and the file is now `--trimmer trimmomatic` only.
  - New settings, matching the Trimmomatic ones they replace: `--fastp_quality` (15), `--fastp_min_len` (36), `--fastp_cut_window` (4), `--fastp_cut_quality` (15).
- PhiX174 is removed by default (`--skip_phix` to keep it). The sequence ships with the pipeline (`assets/contaminants/phix174.fa`, NC_001422.1, 5386 bp) and needs no download. It goes into the same minimap2 index as the host genome, so it costs no extra mapping pass; the primary alignments are counted per reference in that one pass, so `sample_summary.tsv` reports `Host_reads` and `PhiX_reads` apart. `--contaminant_fasta` adds further sequences to the same index.
  - Only the spike-in is removed. Phages that are part of the community are kept on purpose: they carry resistance genes, prophages sit inside bacterial genomes, and `card_hits.tsv` reports which ARGs sit on a viral contig.
- Two FastQC runs instead of three. `FASTQC_TRIMMED` is gone: with host removal on it described an intermediate no later step reads, and fastp writes its own before/after report (MultiQC shows it). `FASTQC_CLEAN` now always runs on the reads the rest of the pipeline uses, not only when host removal ran. On the 14-sample run this was 0.95 h and 14 queue jobs.

### eggNOG-mapper: KEGG at genome level

- `--run_eggnog` with `--eggnog_db` runs eggNOG-mapper on the MAG proteins in one pass (as dbCAN does) and writes `mags/eggnog/eggnog_annotations.tsv` plus `eggnog_mag_summary.tsv` (per MAG: annotated proteins and distinct KO, KEGG pathways, KEGG modules, CAZy families, COG categories).
- This fills a real gap: HUMAnN gives KEGG Orthology for the whole community, and only when `--humann_utility_db` is given, but nothing gave KEGG pathways or modules, and nothing gave function per genome.
- The README now says plainly that **without `--humann_utility_db` no KEGG/KO table is written at all**.

### Faster for the same result

- `BOWTIE2_MAP` asks for 16 cores on TRUBA instead of 56. With `--binning_coverage multi` there are n² of these tasks (14 samples = 196); at 56 cores only 4 fitted in the 224-core allowance at once, so the queue set the wall time.
- `--assembler metaspades|megahit`, default unchanged. MEGAHIT is much faster and far lighter on memory, with shorter contigs; its contig names are rewritten to the SPAdes form the summary reads.
- `--genomad_min_len` (default `0`, every contig). geNomad already guards itself below 2.5 kb by demanding a virus hallmark gene, so raising this only saves time — and it costs the plasmid/virus call of exactly the short contigs most ARGs sit on.

### Results always in the pipeline folder; every module can be switched off

- New required parameter `--study`. Results always go to `results/<study>/` in the pipeline folder, wherever the input data are and whichever folder Nextflow is started from; intermediate files to `work/` there. `--outdir` is gone: a run that gives it stops with a message. Each study keeps its own folder; the same name again replaces its files (`-resume` continues it).
- Each launch writes `pipeline_info/run_info/<date>_<run>/` in its results: the command, every parameter, the samplesheet and the pipeline commit (with any local changes).
- Warnings at the start: Nextflow started outside the pipeline folder (`-resume` would not find the run), the pipeline folder in TRUBA's small home, a study folder that already holds a run.
- New module switches, each with its database then not needed: `--skip_metaphlan`, `--skip_humann`, `--skip_mags`, `--skip_taxonomy`, `--skip_tree`, `--skip_resistome`, `--skip_mobile_elements` (with the existing `--skip_host_removal`, `--skip_assembly`, `--run_dbcan`). The step plan at the start names the switch that skipped each module.
- Test profiles use `--study test` and `test_stub` (results in `results/test/`, `results/test_stub/`).
- `assets/params_example.yaml` now lists every parameter with its default: input, study, every module switch, databases, TRUBA settings and analysis settings, so one parameter file sets a whole run. Unchanged, it reproduces the default run exactly (checked: every task taken from the cache). Decimals are quoted: unquoted, YAML gives Nextflow another number type and `-resume` would run those steps again. `tests/check_params_example.py` (in CI) keeps the file complete.

### End-of-run reports

- `summary/results_overview.{html,md}`: the results in short tables (reads and assembly per sample, MAGs by tier and phylum, species clusters and abundance, resistance genes on contigs and in MAGs, plasmids and viruses, CAZymes, read-based profiles), each followed by the files with the details.
- `pipeline_info/run_performance.{html,md}`: wall time, core-hours asked and used, CPU efficiency and peak memory per stage, step and sample; failed attempts; longest tasks; queue waits. Steps below 50 % CPU efficiency are marked. Both written by `lib/RunReport.groovy` from the trace and the summary tables, for every profile.
- The trace now has the columns these reports read (`process`, `tag`, `attempt`, `queue`, `cpus`, `memory`, `start`, `complete`, ...).

### metaSPAdes stays on debug while it progresses; every parameter in the README

- metaSPAdes stopped at 4 h on `debug` runs on `debug` again, from its checkpoint, as long as the attempt finished at least one more SPAdes stage (files in `spades_checkpoints/<sample>/pipeline_state/`), up to 7 attempts. Only an attempt that finished no new stage sends it to a long queue. In Özlem's run BSH4 would stay on `debug`; BYH2 (twice stopped inside K55) would go to `barbun`.
- README: what the end-of-run reports hold, how the TRUBA queue choice works, and every parameter with its default and meaning. `--help` lists the TRUBA parameters.

### Largest samples first

- Samples enter the pipeline largest first (total FASTQ size), so the longest assemblies start earliest and the final MAG stage, which waits for every sample, is not held up by a deep sample that started last (BYH2 in Özlem's run). The order is printed at the start. Task hashes (`-resume`) and the summary tables (sorted by sample name) do not change.

### TRUBA: job sizes from measured use

- On `debug`, each step asks for the cores it keeps busy and the memory it needs (`ext.truba` in `conf/truba.config`), from Özlem's run (14 pigeon gut samples): e.g. FastQC and Trimmomatic 4 cores instead of 56, geNomad 24, HUMAnN 48. In that run the same tasks asked for 5,325 core-hours and used 2,221 (42 %); several steps were below 5 %, which TRUBA's efficiency check flags.
- Time asked on a long queue after a `debug` time limit: at least 24 h and 2 × (was 3 ×) the work done on `debug` (BYH2 needed 7.6 h on `barbun` from its checkpoint).

### TRUBA: a step that does not fit on debug moves to a longer queue by itself

- `-profile truba` starts every step on `debug`. When SLURM shows that `debug` stopped a step (time-limit or out-of-memory line in the job log, `sacct` state, or exit 140 after the whole time limit), the step is sent once more to the long queue that `sbatch --test-only` says would start it first (`barbun`, `orfoz`, `hamsi`), in the job shape that queue requires and with enough time and memory. Out of memory that `debug` can still cover stays on `debug` with twice the memory. Any other error is retried once, as before. `lib/TrubaQueue.groovy`, `conf/truba.config`.
- Report per sample: `pipeline_info/truba_queue_report.md` and `.tsv` (which steps fitted on debug, the evidence, the queues compared, the queue chosen, wait and run time), plus a summary line at the end of the run.
- `-resume` remembers a step that proved too small for `debug` and sends it straight to a long queue.
- Fixed: `--truba_queue hamsi` (and `orfoz`, `barbun`) did not work: these queues refuse Nextflow's `-c N`; jobs now ask `-N 1 --ntasks-per-node=N --cpus-per-task=1`.
- Fixed: time limits no longer depend on `resourceLimits` trimming 8–24 h label requests down to 4 h without an error; every job's time is set explicitly.
- metaSPAdes no longer retries six times on `debug`: an attempt stopped at 4 h goes to a long queue and continues from its checkpoint (a single SPAdes stage longer than 4 h looped on `debug`).
- `executor.queueSize` 4 → 40 and `submitRateLimit` 10 → 30 per minute, within TRUBA's limits (100 submitted jobs per user, 40 running per user on `debug` and `barbun`). At the start of a run the pipeline reads the limit (`sacctmgr`) and the user's jobs (`squeue`) and warns if the run could reach it.
- New parameters `--truba_escalate`, `--truba_long_queues`, `--truba_queue_shapes`; with `-profile truba` the job limits are 112 cores, 243 GB, 72 h.
- `truba/run_on_debug.sh` finds Nextflow on the `PATH` (it assumed `/arf/scratch/$USER/bin`).
- Test without TRUBA: `tests/truba/run_test.sh` (fake SLURM with TRUBA's rules).

Not yet run on TRUBA itself. Tested locally with Nextflow 26.10.7 and 25.10.4 on the stub pipeline and a fake SLURM: time limit → `barbun`, out of memory beyond debug → `orfoz` 112 cores, out of memory within debug → `debug`, ordinary error and exit 140 without SLURM evidence → no move, a run stopped and resumed → `debug` skipped, long-queue time limit → twice the time, `--truba_escalate false`, no estimates from `sbatch`, `--truba_queue hamsi`.

### Module clean-up

- Removed the `stub:` blocks of MAG_FILTER, SUMMARY and SOFTWARE_VERSIONS. They were character-for-character copies of their `script:` blocks; Nextflow runs the script block under `-stub` when a process defines no stub, so the stub run still checks these three steps and still writes their tables.
- Removed 19 `emit:` labels that no subworkflow reads. The output declarations stay, so every file is still published; only the unused channel names are gone.
- `bin/summarize.py`: the two DIAMOND columns the summary does not use are now named `_qlen` and `_bits`, with a comment saying they stay in the published output for the user.
- `.gitignore`: also ignore Nextflow report files written outside `--outdir` (`trace*.tsv`, `timeline*.html`, `report*.html`, `dag*.html`), so a run started with `-with-trace` in the repo folder leaves nothing behind.
- `docs/methods.md`: corrected the contig-length note. 1,500 bp is the shortest contig MetaBAT2 accepts, not its recommendation; its default is 2,500 bp. The entry now also says that 2,000 bp has not been compared against 1,500 bp on our data.

Verified: `nextflow lint` passes and `-profile test_stub -stub` gives the same output files and byte-identical summary tables as before, for the full run and with `--skip_assembly`, `--binning_coverage single` and without the CheckM2/CARD databases.

### Repository layout and documentation

- `main.nf` is split into an entry script, `workflows/autoshotgun.nf` and six subworkflows in `subworkflows/local/` (read_preparation, read_profiling, assembly, binning, mag_analysis, contig_annotation); the samplesheet functions are in `subworkflows/local/utils_autoshotgun.nf`. **Results do not change:** the stub run gives the same output files, summary tables and software versions, and every task the same CPU, memory and time, as before (also with `--skip_assembly`, `--binning_coverage single` and without CheckM2/CARD). Task names in the log and in `versions.yml` now carry the subworkflow (`AUTOSHOTGUN:MAG_ANALYSIS:CHECKM2`); `software_versions.yml` and the TRUBA job names use the short name as before. Runs started before this change cannot be continued with `-resume`.
- README shortened to an overview; the details moved to `docs/`: `usage.md` (new), `methods.md` (settings and why, a methods paragraph, scope and limitations), `output.md` (by pipeline stage), `troubleshooting.md` (new), `resources.md` (new). References moved to `CITATIONS.md`.
- `CONTRIBUTING.md` (layout, adding a step, tests), GitHub issue and pull request templates.

### Other changes

Tested on TRUBA: `-profile test,truba,singularity` runs to the end (16 min).

- TRUBA: SLURM job names contain only letters, digits and `_ . -` (TRUBA's sbatch refused names like `nf-PREPARE_READS_(T2)`).
- `--max_cpus` / `--max_memory` from a profile are now used. They were read before the profiles, so the limits came from the machine running Nextflow.
- Test profile: no fixed 6 GB for metaSPAdes, so `-profile test,truba` gets truba's 110 GB (metaSPAdes ran out of memory with 56 threads).
- Nextflow 26: per-sample output folders (HUMAnN, bowtie2 logs) are set as closures; 26.10.7 refused the old form.
- CI: lint and the stub run on Nextflow 25.10.4 and 26.10.7.
- FastQC 0.12.1 (nf-core image) instead of 0.13.0: the 0.13.0 image failed on real data while writing the report icons ("image == null!").
- FastQC runs Java with the C locale, headless and with its temporary files in the task folder (0.12.1 failed the same way on TRUBA, so the version was not the cause). A FastQC failure is retried once and then skipped: FastQC only feeds MultiQC, so the rest of the run continues.
- TRUBA debug past 4 h: `truba/run_on_debug.sh` runs Nextflow as a chain of debug jobs (each round submits the next with `--dependency=afterany`, stops Nextflow 10 min before the limit, the next round resumes; the chain ends when the pipeline does).
- metaSPAdes keeps its working folder in `work/spades_checkpoints/` and continues from SPAdes' last checkpoint after a stopped attempt; on debug up to 6 retries.
- Every step is retried once after any error, not only after memory/time signals (on TRUBA Singularity itself sometimes crashes at start-up, exit 2). A step that fails twice stops the run as before.
- Summary: without geNomad (no `--genomad_db`), `Plasmid_contigs`, `Viral_contigs` and `Mobile_element` say NA (not analysed) instead of 0 / `-`.
- Software versions for MultiQC: extra lines from a tool that prints its version over several lines are skipped, and names are quoted. One such line was read as a step name with a leading space, and MultiQC could not read the YAML ("expected <block end>"). Values are written as JSON strings, so a backslash in a version text no longer breaks it ("unknown escape character"). HUMAnN and DIAMOND versions are taken as the version number only (HUMAnN printed Python warnings, which ended up in the version list).
- GTDB-Tk classify: temporary folder given as a short link (`/tmp/gtdbtk_*` pointing into the task folder). The full task-folder path made Python's socket path longer than Linux allows ("AF_UNIX path too long").
- Samplesheet metadata: extra columns (e.g. `group`, `sex`, `age`) are carried into every summary table with a `Sample` column and the MultiQC sample table, right after `Sample`. Two different values for one sample stop the run with the line number. Adding columns does not invalidate `-resume` (only the summary runs again).
- `assets/params_example.yaml`: a parameter file with every database, linked from the README and docs/truba.md.
- DAS Tool: a sample where no bin reaches the score threshold now gets 0 bins and the run continues. The bin count (`ls | wc -l`) failed under `pipefail` when there were no bins, so the script stopped before that check (S36, PRJEB19090).
- TRUBA: GTDB-Tk asks for `--mem=170G` per node (runs on debug); no retry after the 4 h limit on debug for other steps.
- docs/truba.md: Java module, Nextflow install and version, `screen` vs. a SLURM job for Nextflow, lock errors, queues.

## v0.1.0 (2026-12-09)

First version: reads → host removal → MetaPhlAn/HUMAnN → metaSPAdes → multi-sample binning (MetaBAT2, MaxBin2, CONCOCT, DAS Tool)
→ CheckM2 → GTDB-Tk → dRep → CoverM → IQ-TREE → AMRFinderPlus → contig-level CARD + geNomad → dbCAN (optional) → summary tables, MultiQC.
Profiles: docker, singularity, apptainer, conda, truba, test, test_stub. CI: lint, stub, small real test.
