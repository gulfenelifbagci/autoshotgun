#!/bin/bash
# fake sacctmgr for tests/truba/run_test.sh: TRUBA's QOS limits (December 2026); FAKE_MAXSUBMIT overrides MaxSubmitPU
echo "normal|${FAKE_MAXSUBMIT:-100}"
