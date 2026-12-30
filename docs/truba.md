# Running autoshotgun on TRUBA

TRUBA is the ARF cluster of TÜBİTAK ULAKBİM. This guide covers the one-time setup, running the pipeline, and keeping a run alive when your SSH connection ends.
The steps were tested on `arf-ui1` in December 2026 with `-profile test,truba,singularity`: the full test finished in 16 minutes.

## 1. One-time setup

Work in scratch, not in home: the home quota is small.

**Java 17+.** Nextflow needs Java 17 or newer. The system `java` on the login nodes is Java 8, but TRUBA has newer Java as a module:

```bash
module load lib/java/jdk-17
java -version          # must say 17 (or newer)
```

`module avail java` shows nothing, because the module is under `lib/java/`. To list all Java modules: `module -t avail 2>&1 | grep -i jdk`.

**Nextflow.** Nextflow is a single file. Install it in scratch:

```bash
mkdir -p /arf/scratch/$USER/bin && cd /arf/scratch/$USER/bin
curl -s https://get.nextflow.io | bash
```

**Nextflow version.** autoshotgun needs Nextflow 25.04 or newer. It is tested with 25.10.4 and 26.10.7: GitHub Actions runs both, and TRUBA was tested with 26.10.7.
Set `NXF_VER` to fix the version, so every run of a study uses the same one. Nextflow downloads that version the first time.

**Make it permanent.** Add these lines to `~/.bashrc`, so every login has them:

```bash
echo 'module load lib/java/jdk-17'                 >> ~/.bashrc
echo 'export PATH=/arf/scratch/$USER/bin:$PATH'   >> ~/.bashrc
echo 'export NXF_VER=26.10.7'                      >> ~/.bashrc
source ~/.bashrc
nextflow -version      # version 26.10.7
```

**Containers.** `singularity` and `apptainer` are both installed on TRUBA (`/usr/bin/`), so no module is needed. Use `-profile truba,singularity`. The images are downloaded the first time they are needed, into `/arf/scratch/$USER/nxf_cache/singularity`.

**The pipeline:**

```bash
cd /arf/scratch/$USER
git clone https://github.com/gulfenelifbagci/autoshotgun.git
cd autoshotgun
git pull               # before each new run: get the latest version
```

**Test it.** The stub test runs on the login node in seconds, with no tools. The real test then runs through SLURM:

```bash
nextflow run main.nf -profile test_stub -stub
nextflow run main.nf -profile test,truba,singularity --truba_queue debug
```

**Your own data.** Make a samplesheet ([assets/samplesheet_example.csv](../assets/samplesheet_example.csv); runs of one person share the same `sample` name) and a parameter file from [assets/params_example.yaml](../assets/params_example.yaml) (your paths instead of `YOUR_USER`, and a `study` name). Keep both outside git, and keep a copy elsewhere; each run also copies them into its results. Then, from the pipeline folder:

```bash
cd /arf/scratch/$USER/autoshotgun
nextflow run main.nf -profile truba,singularity -params-file my_params.yaml -resume
```

The results go to `results/<study>/` and the intermediate files to `work/`, both in the pipeline folder (in scratch).

## 2. Keeping a run alive when the SSH session ends

There are two kinds of process in a run:

| process | where it runs | when your SSH session ends |
|---|---|---|
| the tool jobs (`nf-METASPADES-T1`, ...) | SLURM, on compute nodes | they keep running |
| Nextflow itself (`nextflow run ...`) | the login node | **it stops**, unless it is inside `screen` (or is a SLURM job itself) |

Nextflow is the manager: it waits for each job, then submits the next step with its output. If Nextflow stops, the running jobs finish, but nothing submits the next steps, and the finished jobs are not recorded.

### Recommended: `screen`

```bash
screen -S autoshotgun                      # 1. open a screen session
cd /arf/scratch/$USER/autoshotgun
nextflow run main.nf -profile truba,singularity ... -resume
                                           # 2. detach: Ctrl-A, then D -> "[detached]"
                                           #    now you can log out or close the laptop
screen -ls                                 # 3. later: list your sessions
screen -r autoshotgun                      #    and attach again (Ctrl-A, D to leave again)
```

- **One login node only.** A screen session exists only on the login node where it was started: check the prompt for `arf-ui1`, `arf-ui2` and so on. If `screen -ls` says "No Sockets found", you are probably on another login node; go back with `ssh arf-ui1` from TRUBA.
- **Don't type `exit` inside screen while the run is going.** That closes the session and stops Nextflow. Type `exit` once the run has finished.
- **Check without attaching:** `squeue -u $USER` lists the running jobs, and `tail -f .nextflow.log` in the pipeline folder follows the log (`Ctrl-C` stops following; the run continues).

### Alternative: Nextflow as a chain of debug jobs (past the 4 h limit)

`debug` starts jobs at once, but stops them after 4 h. `truba/run_on_debug.sh` runs Nextflow itself as a 1-core `debug` job, and keeps the run going past 4 h:

1. At its start, the job submits the next round, which waits for it to end (`--dependency=afterany`).
2. 10 minutes before the 4 h limit, it stops Nextflow cleanly.
3. The next round starts and continues with `-resume`.
4. When the pipeline finishes, or fails for another reason, the waiting round is cancelled, so the chain ends.

Submit it from the autoshotgun folder. Everything after the script name is passed to `nextflow run main.nf`:

```bash
cd /arf/scratch/$USER/autoshotgun
sbatch truba/run_on_debug.sh -profile truba,singularity --input samplesheet.csv --study guvercin ...
squeue -u $USER                  # autoshotgun_nf (Nextflow), the next round (waiting: Dependency) and the tool jobs
tail -f autoshotgun_nf_*.log     # Nextflow's output, one log file per round
```

No `screen` is needed: everything is a SLURM job. To stop the whole run, cancel the next round first, then the running round: `scancel -n autoshotgun_nf`.

**Steps longer than 4 h.** Every tool job on `debug` also has the 4 h limit. A step that does not fit is moved to a longer queue by itself: see [section 4](#4-queues-a-step-that-does-not-fit-on-debug). Steps running when a round ends are stopped, and run again in the next round.

**Limits of the chain:**
- **Round limit:** at most 12 rounds (48 h) by default, so a run that never finishes cannot loop forever. Change it with `sbatch --export=ALL,AUTOSHOTGUN_MAX_ROUNDS=20 truba/run_on_debug.sh ...`.
- **Cores:** the Nextflow job takes 1 core. With 4 tool jobs of 56 cores, that is 225 cores, one over the 224-core `debug` limit, so the 4th tool job waits until another ends.
- **Compute nodes can run `sbatch`** on TRUBA (December 2026: a chain of database-download jobs built the same way ran there). If a round's log says "could not submit the next round", use `screen` instead.

## 3. When something goes wrong

- **`-resume` continues.** Whatever stopped a run (a dropped connection, a failed step, a time limit), run the same command again with `-resume`. Finished steps are taken from `work/` ("cached"), and only the rest runs. Keep `work/` until you have checked the results.
- **"Unable to acquire lock on session"** means an earlier Nextflow is still running, or stopped without cleaning up.
  1. `ps -u $USER -o pid,cmd | grep '[n]extflow'`: if it shows a process, the old run is alive. Stop it with `kill <PID>`; Nextflow cancels its own jobs.
  2. If nothing shows, check `squeue -u $USER` for leftover `nf-...` jobs and cancel them with `scancel <JOBID>`.
  3. Remove the lock. The error message gives the exact path, `.nextflow/cache/<session id>/db/LOCK`. Then restart with `-resume`.
- **A failed step.** Nextflow prints the work folder of the failed task. The tool's error is in `.command.err` in that folder, and the SLURM job log is `.command.log`.
- **SSH keeps dropping ("Operation timed out").** Add a keep-alive on your own computer, in `~/.ssh/config`:
  ```
  Host *
      ServerAliveInterval 60
      ServerAliveCountMax 5
  ```

## 4. Queues: a step that does not fit on debug

`-profile truba` starts every step on `debug`, which starts at once but stops a job after 4 h. Most steps fit. When one does not, the pipeline moves that step, and only that step, to a longer queue:

1. **It checks the job.** A failed `debug` job counts as "debug was too small" only when SLURM itself says so: the line `CANCELLED ... DUE TO TIME LIMIT` or an `oom_kill` line in the job log (`.command.log`), or the state `TIMEOUT` / `OUT_OF_MEMORY` in `sacct`, or exit status 140 after the job ran its whole time limit. Any other failure is an ordinary error: it is tried once more on `debug`, as before.
2. **It compares the long queues.** It asks `sbatch --test-only` when a job of the right shape would start on each queue in `--truba_long_queues` (default `barbun,orfoz,hamsi`). The shape is what each queue requires: 20 cores per job on `barbun`, 56 on `hamsi`, 56 or 112 on `orfoz`, with the step's memory per core under the queue's limit, and the time it needs (below).
3. **It sends the step again**, to the queue with the earliest estimated start. A queue that cannot give the memory is skipped; a queue that refuses the shape is skipped. If SLURM gives no estimate at all, the first queue that fits is used.

| what stopped it on debug | next attempt |
|---|---|
| the 4 h limit | a long queue; time: at least 24 h, and at least 2 × the work done on debug (4 h × 56 cores) at the new core count (22 h on `barbun`'s 20 cores, so 24 h). In Özlem's run, BYH2 needed 7.6 h on `barbun` after two `debug` attempts. |
| memory, and debug can give twice as much (up to 56 × 2170 MB = 121 GB) | `debug` again, with twice the memory (more cores) |
| memory, more than debug can give | a long queue with twice the memory (220 GB fits only `orfoz` with 112 cores) |
| metaSPAdes: the 4 h limit, but the attempt finished at least one more SPAdes stage | `debug` again, from the checkpoint (up to 7 attempts there): no queue waiting |
| metaSPAdes: the 4 h limit and no new stage finished (one stage longer than 4 h) | a long queue, from the checkpoint |
| the time limit of a long queue | the same comparison, with twice the time (at most 72 h) |

**metaSPAdes** keeps its working folder in `work/spades_checkpoints/<sample>`, so every next attempt continues from the checkpoint the previous one left, also on another queue with another core count (`--restart-from last` allows `-t` and `-m` to change). SPAdes marks every finished stage with a file in `pipeline_state/`; the pipeline counts them after each `debug` attempt. In Özlem's run (December 2026) BSH4 finished on `debug` in its second attempt, while BYH2 stopped twice inside the same stage (K55): with this rule BSH4 stays on `debug` and only BYH2 goes to `barbun`.

**`-resume` remembers.** A step that proved too small for `debug` skips `debug` when the same run is continued with `-resume` (also in the next round of `truba/run_on_debug.sh`), and goes straight to the queue that would start it first then. Changing the queue does not change Nextflow's task cache: finished steps stay finished.

**The report.** `pipeline_info/truba_queue_report.md` (and `.tsv`) says, for each sample, which steps fitted on `debug`, which did not, the evidence from SLURM, the start estimate of each queue, the queue chosen, and how long the job then waited and ran. It is rewritten after each decision and at the end of the run, and the end of the run prints a one-line summary:

```
TRUBA queues: 84 tasks fitted on debug, 2 needed a longer queue (METASPADES B -> barbun, METASPADES C -> orfoz).
```

Each decision is also printed when it is made (`WARN: [METASPADES BYH2] attempt 1 on debug stopped by the time limit ...`), and kept in `pipeline_info/truba_queue/`. Nextflow's own summary line counts the stopped `debug` attempts as failed (`failed=2`) although the run succeeded.

**SLURM's estimates are pessimistic.** They assume every running job uses its whole time limit, so a job usually starts earlier than estimated. They are used to compare queues, not as a promise. In December 2026, `barbun` (20 cores) gave the earliest start by days: a 56-core job waits for a whole free node on `hamsi` or `orfoz`.

**Settings:**

| parameter | default | |
|---|---|---|
| `--truba_queue` | `debug` | `barbun`, `hamsi` or `orfoz`: every step on that queue (24 h, doubled on a retry), no comparison |
| `--truba_escalate` | `true` | `false`: a step that does not fit on `debug` stops the run, as in earlier versions |
| `--truba_long_queues` | `barbun,orfoz,hamsi` | the queues compared |
| `--truba_queue_shapes` | `barbun:20:9500,hamsi:56:3400,orfoz:56:2170,orfoz:112:2170` | queue : cores per job : most memory per core (MB); the smallest shape that fits is used |

Do not lower `--max_cpus`, `--max_memory` or `--max_time` with `-profile truba`: they are the upper limits of one job (112 cores, 243 GB, 72 h), and a lower value would cut a long-queue request back without an error.

## 5. Resources per job (set by `-profile truba`)

| | on `debug` | on a long queue |
|---|---|---|
| time limit | 4 h | 24–72 h (see above) |
| cores per job | what the step keeps busy (table in `conf/truba.config`, `ext.truba`): 4 for FastQC and Trimmomatic, 24 for geNomad, 48 for HUMAnN, 56 for metaSPAdes, MetaPhlAn and Bowtie2, ... | the queue's shape: 20 (`barbun`), 56 (`hamsi`), 56 or 112 (`orfoz`) |
| memory | about 1.5–2 × the step's peak, at most cores × 2170 MB | the same total, or twice after running out of memory |
| request | `-c 56 --mem-per-cpu ...` | `-N 1 --ntasks-per-node=N --cpus-per-task=1 --mem-per-cpu ...`: the long queues refuse `-c N` |

**Why not 56 cores for everything.** TRUBA checks how busy each job keeps the cores it asked for, warns when a job stays far below, and can lower the user's core allowance. In Özlem's run (December 2026, 14 samples) every multi-core step asked for 56 cores: Trimmomatic kept 2.6 busy, FastQC 2, GTDB-Tk's classification 1, and the whole run used 42 % of the 5,325 core-hours it asked for. The job sizes in `conf/truba.config` come from that run's trace; `pipeline_info/run_performance.html` shows the same numbers for every new run, so the table can be adjusted.

Other settings in `conf/truba.config`:
- **Job names** contain only letters, digits and `_ . -`, because TRUBA's `sbatch` refuses `( ) [ ] { }`, spaces and Turkish letters.
- **Memory** is sent per CPU (`--mem-per-cpu`), because TRUBA limits memory per CPU. GTDB-Tk is the exception on `debug`: it asks for `--mem=170G` per node, which runs on `debug` although it is more than 2170 MB per CPU.
- **Up to 40 jobs are submitted at once** (`executor.queueSize`), at most 30 per minute. TRUBA's limits (December 2026, `sacctmgr show qos`): 100 submitted jobs per user over all queues, 40 running per user on `debug` and on `barbun`, 224 cores per user. 40 leaves room for the `run_on_debug.sh` chain and a second run. At the start of a run the pipeline reads the limit and your jobs in `squeue`, and warns if this run could reach it: `sbatch` refuses jobs above the limit, and Nextflow counts a refused job as a failed task. To check the limits yourself: `sacctmgr -n -P show qos format=Name,MaxJobsPU,MaxSubmitPU`.
- **Testing the queue choice without TRUBA:** `bash tests/truba/run_test.sh` runs the stub pipeline on a fake SLURM that follows these rules (about 3 minutes).
