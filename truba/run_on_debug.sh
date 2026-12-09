#!/bin/bash
# Runs Nextflow itself as a SLURM job on TRUBA's debug queue (4 h limit) and keeps the run going past 4 h:
# each round submits the next round at its start (--dependency=afterany on itself), stops Nextflow cleanly
# 10 min before the limit, and the next round continues with -resume. When the pipeline finishes or fails
# for another reason, the next round is cancelled, so the chain ends.
#
# Submit from the autoshotgun folder; everything after the script name goes to `nextflow run main.nf`:
#   sbatch truba/run_on_debug.sh -profile truba,singularity --truba_queue debug --input samplesheet.csv ...
#
# Limits:
#   - only Nextflow is chained: each tool job still has the 4 h limit, and a step is restarted, not continued;
#     a step that needs more than 4 h (metaSPAdes on a deep sample) must run on hamsi (--truba_queue hamsi)
#   - steps running at a round change are stopped and run again in the next round
#   - AUTOSHOTGUN_MAX_ROUNDS (default 12 = 48 h) stops a chain that never finishes
#
#SBATCH -J autoshotgun_nf
#SBATCH -p debug
#SBATCH -c 1
#SBATCH --mem-per-cpu=2000M
#SBATCH -t 04:00:00
#SBATCH --signal=B:USR1@600
#SBATCH -o autoshotgun_nf_%j.log

set -u
ROUND=${AUTOSHOTGUN_ROUND:-1}
MAX_ROUNDS=${AUTOSHOTGUN_MAX_ROUNDS:-12}
cd "${SLURM_SUBMIT_DIR:?submit this script with sbatch, from the autoshotgun folder}"
SCRIPT="$SLURM_SUBMIT_DIR/truba/run_on_debug.sh"

module load lib/java/jdk-17 2>/dev/null
export PATH=/arf/scratch/$USER/bin:$PATH
export NXF_VER=${NXF_VER:-26.10.7}
export NXF_OPTS=${NXF_OPTS:--Xms512m -Xmx1400m}   # fits the 2000 MB this job asks for
export NXF_ANSI_LOG=false

echo "[$(date '+%F %T')] round $ROUND of at most $MAX_ROUNDS, job $SLURM_JOB_ID on $(hostname)"

# 1. the next round, waiting for this one to end (submitted first, so it exists even if this job is killed hard)
NEXT=""
if [ "$ROUND" -lt "$MAX_ROUNDS" ]; then
    NEXT=$(sbatch --parsable --dependency=afterany:"$SLURM_JOB_ID" \
        --export=ALL,AUTOSHOTGUN_ROUND=$((ROUND + 1)),AUTOSHOTGUN_MAX_ROUNDS="$MAX_ROUNDS" \
        "$SCRIPT" "$@") || NEXT=""
    if [ -n "$NEXT" ]; then
        echo "next round: job $NEXT (starts when this job ends)"
    else
        echo "WARNING: could not submit the next round; this run stops at the 4 h limit"
    fi
else
    echo "WARNING: last round ($MAX_ROUNDS); set AUTOSHOTGUN_MAX_ROUNDS higher to allow more"
fi

# 2. Nextflow; on USR1 (10 min before the limit) stop it cleanly so the next round can resume
STOPPING=0
on_time_limit() {
    STOPPING=1
    echo "[$(date '+%F %T')] 4 h limit near: stopping Nextflow; job ${NEXT:-none} continues with -resume"
    kill -TERM "$NF_PID" 2>/dev/null
}
trap on_time_limit USR1

nextflow run main.nf -resume "$@" &
NF_PID=$!
STATUS=0
while kill -0 "$NF_PID" 2>/dev/null; do
    wait "$NF_PID"      # returns early when USR1 arrives; then wait again until Nextflow has shut down
done
wait "$NF_PID" 2>/dev/null
STATUS=$?

# 3. finished or failed on its own: the chain ends here
if [ "$STOPPING" -eq 0 ]; then
    if [ -n "$NEXT" ]; then
        scancel "$NEXT"
        echo "next round $NEXT cancelled"
    fi
    if [ "$STATUS" -eq 0 ]; then
        echo "[$(date '+%F %T')] pipeline finished (round $ROUND)"
    else
        echo "[$(date '+%F %T')] Nextflow stopped with exit status $STATUS: see the error above; fix it, then submit again (finished steps are kept)"
    fi
fi
exit "$STATUS"
