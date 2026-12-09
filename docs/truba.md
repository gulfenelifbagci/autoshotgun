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

### Alternative: Nextflow as a SLURM job

Nextflow can also run as a 1-core SLURM job; then it survives even a reboot of the login node. The catch on TRUBA is the time limit. Nextflow has to run until the last step is done:
- **`debug`** stops jobs after 4 h. Use it only for short runs, such as the test.
- **`hamsi`** has no such short limit, but it requires 56 cores per job, and a manager that mostly waits would hold a whole node for days.

So for real runs use `screen`, and use a job only for short runs:

```bash
#!/bin/bash
#SBATCH -J autoshotgun_main
#SBATCH -p debug
#SBATCH -c 1
#SBATCH -t 04:00:00
#SBATCH -o autoshotgun_main_%j.log
module load lib/java/jdk-17
export PATH=/arf/scratch/$USER/bin:$PATH
export NXF_VER=26.10.7
cd /arf/scratch/$USER/autoshotgun
nextflow run main.nf -profile test,truba,singularity --truba_queue debug -resume
```

Save the script as `run_nextflow.sh` and submit it with `sbatch run_nextflow.sh`. This only works if compute nodes are allowed to submit jobs (`sbatch`), which was not tested on TRUBA. Check the log file it writes for "sbatch: command not found" or a permission error.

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

## 4. Queues and resources (set by `-profile truba`)

| | `debug` (default) | `hamsi` (`--truba_queue hamsi`) |
|---|---|---|
| time limit | 4 h | 3 days (`conf/truba.config` asks for 24 h, doubled on a retry) |
| cores per job | 56 for every multi-core step, 1 for small steps | 56 (hamsi requires it) |
| memory | 110 GB per 56-core job (2011 MB per CPU, under the 2170 MB limit) | the same |
| jobs at once | 4, which is TRUBA's 224-core user limit | 4 |
| use for | the test, small runs | real data: metaSPAdes and GTDB-Tk need more than 4 h, and GTDB-Tk needs more memory per CPU than `debug` allows |

Other settings in `conf/truba.config`:
- **Job names** contain only letters, digits and `_ . -`, because TRUBA's `sbatch` refuses `( ) [ ] { }`, spaces and Turkish letters.
- **Memory** is sent per CPU (`--mem-per-cpu`), because TRUBA limits memory per CPU.
