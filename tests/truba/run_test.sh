#!/bin/bash
# Local test of the TRUBA queue choice (lib/TrubaQueue.groovy) with a fake SLURM (tests/truba/fake_slurm.py),
# on the stub pipeline. No TRUBA, tools or databases needed; takes about 3 minutes.
#
#   bash tests/truba/run_test.sh            # from the autoshotgun folder
#
# The fake cluster follows TRUBA's rules (scratch folder, job shapes of the long queues, debug's 4 h limit) at a
# time scale of 1 h = FAKE_HOUR_SECONDS s. Three tasks are made to misbehave:
#   METASPADES B  needs 6 h on 56 cores        -> stopped at 4 h on debug, must go to a long queue (barbun: earliest)
#   METASPADES C  needs 150 GB                 -> out of memory on debug (110 GB); 220 GB fits only orfoz (112 cores)
#   FILTER_CONTIGS A needs 3 GB                -> out of memory with 2 GB; debug can give 4 GB: stays on debug
#   METASPADES A  needs 6 h on 56 cores, progressing -> stopped at 4 h, but a new SPAdes stage finished: debug again
# then the run is resumed, which must take everything from the cache.
set -euo pipefail
cd "$(dirname "$0")/../.."
REPO=$PWD
T=${TMPDIR:-/tmp}/autoshotgun_truba_test
rm -rf "$T" && mkdir -p "$T/bin" "$T/scratch"
for c in sbatch squeue scancel sacct; do ln -s "$REPO/tests/truba/fake_slurm.py" "$T/bin/$c"; done
ln -s "$REPO/tests/truba/fake_sacctmgr.sh" "$T/bin/sacctmgr"
chmod +x "$REPO/tests/truba/fake_slurm.py"

export PATH="$T/bin:$PATH"
export FAKE_STATE="$T/slurm" FAKE_SCRATCH="$T/scratch" FAKE_HOUR_SECONDS=${FAKE_HOUR_SECONDS:-2}
export FAKE_ESTIMATES="barbun=84,orfoz=290,hamsi=300"       # what --test-only answers (hours from now)
export FAKE_WAIT="barbun=1,orfoz=1,hamsi=1"                 # how long a real job waits before it starts
export FAKE_DURATIONS="METASPADES-B=6,METASPADES-A=6"       # hours at 56 cores
export FAKE_SPADES="METASPADES-A=9"                         # A progresses (new SPAdes stage per attempt), B does not
export FAKE_CKPT_DIR="$T/scratch/work/spades_checkpoints"
export FAKE_MEMNEED="METASPADES-C=150,FILTER_CONTIGS-A=3"   # GB
export NXF_ANSI_LOG=false
NF=${NEXTFLOW:-nextflow}

rm -rf "$REPO/results/truba_test"
cd "$T/scratch"
run() {
    "$NF" run "$REPO/main.nf" -profile test_stub,truba -stub -c "$REPO/tests/truba/harness.config" \
        -w "$T/scratch/work" --study truba_test \
        --max_cpus 112 --max_memory 243.GB --max_time 72.h "$@"
}
echo "== first run"
run > run1.log 2>&1 || { tail -40 run1.log; exit 1; }
cp "$REPO/results/truba_test/pipeline_info/truba_queue_report.tsv" report_run1.tsv
cp "$REPO/results/truba_test/pipeline_info/trace.tsv" trace_run1.tsv
echo "== resumed run"
run -resume > run2.log 2>&1 || { tail -40 run2.log; exit 1; }

R="$REPO/results/truba_test/pipeline_info"
fail=0
check() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fail=1; fi; }
check "report written"                         "[ -s $R/truba_queue_report.md ] && [ -s $R/truba_queue_report.tsv ]"
check "B: debug time limit proved by SLURM"    "grep -q 'METASPADES.*B.*cancelled due to time limit' $R/truba_queue_report.tsv"
check "B: sent to barbun (earliest estimate)"  "awk -F'\t' '\$2==\"METASPADES\" && \$3==\"B\" && \$5==\"barbun\"' $R/truba_queue_report.tsv | grep -q ."
check "B: barbun job asked 20 cores per node"  "grep 'nf-METASPADES-B' $FAKE_STATE/calls.log | grep '\"partition\": \"barbun\"' | grep -q '\"ntasks_per_node\": 20'"
check "C: out of memory proved by SLURM"       "grep -q 'METASPADES.*C.*out-of-memory' $R/truba_queue_report.tsv"
# The core count is pinned (--assembly_cpus), so C cannot be sent to orfoz, which has no 20-core job shape.
# It goes to barbun, which gives the 150 GB it needs at 20 cores, and the pin holds there too.
check "C: sent to barbun, still 20 cores"      "awk -F'\t' '\$2==\"METASPADES\" && \$3==\"C\" && \$5==\"barbun\"' $R/truba_queue_report.tsv | grep -q . && grep 'nf-METASPADES-C' $FAKE_STATE/calls.log | grep -q '\"ntasks_per_node\": 20' && ! grep 'nf-METASPADES-C' $FAKE_STATE/calls.log | grep -qE '\"ntasks_per_node\": (40|56|112)'"
check "A: FILTER_CONTIGS stayed on debug"      "awk -F'\t' '\$2==\"FILTER_CONTIGS\" && \$3==\"A\" && \$5==\"debug\"' $R/truba_queue_report.tsv | grep -q ."
check "A: metaSPAdes progressing, stayed on debug"  "awk -F'\t' '\$2==\"METASPADES\" && \$3==\"A\" && \$5==\"debug\"' $R/truba_queue_report.tsv | grep -q . && ! grep -v test_only $FAKE_STATE/calls.log | grep 'nf-METASPADES-A' | grep -qE '\"partition\": \"(barbun|orfoz|hamsi)\"' && grep -q 'METASPADES.A.*progress' $R/truba_queue/events.tsv"
check "debug jobs never ask more than 4 h"     "! grep '\"partition\": \"debug\"' $FAKE_STATE/calls.log | grep -v test_only | grep -q '\"time\": \\([5-9]\\|[1-9][0-9]\\)'"
check "long jobs never use -c N"               "! grep -E '\"partition\": \"(barbun|hamsi|orfoz)\"' $FAKE_STATE/calls.log | grep -v test_only | grep -q '\"cpus_per_task\": [2-9]'"
check "no submit-limit warning (limit 100, 40 at once)" "! grep -q 'allows 100 submitted jobs' run1.log"
check "report printed at the end of the run"   "grep -q 'TRUBA queues:' run1.log"
check "both runs report the same tasks"        "[ \$(wc -l < report_run1.tsv) -eq \$(wc -l < $R/truba_queue_report.tsv) ]"
check "resume took every task from the cache"  "[ -z \"\$(awk -F'\t' 'NR>1 && \$7!=\"CACHED\" && \$4 !~ /SOFTWARE_VERSIONS|MULTIQC/' $R/trace.tsv)\" ]"   # these two always run again
echo
echo "logs: $T/scratch; report: $R/truba_queue_report.md"
exit $fail
