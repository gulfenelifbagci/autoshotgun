#!/usr/bin/env bash
# Prints the command, stderr and stdout of every failed task of the last Nextflow run (for CI logs)
set -u
nextflow log last -f name,status,exit,workdir 2>/dev/null | awk -F'\t' '$2 == "FAILED"' | while IFS=$'\t' read -r name status exit wd; do
    echo "::group::FAILED ${name} (exit ${exit})"
    echo "--- ${wd}/.command.sh"; cat "${wd}/.command.sh" 2>/dev/null
    echo "--- .command.err (last 60 lines)"; tail -60 "${wd}/.command.err" 2>/dev/null
    echo "--- .command.out (last 30 lines)"; tail -30 "${wd}/.command.out" 2>/dev/null
    echo "::endgroup::"
done
