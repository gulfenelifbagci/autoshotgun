#!/usr/bin/env python3
"""Collects the versions.yml of every task into:
  software_versions.yml              (pipeline_info/: one entry per step, tool: version)
  software_versions_mqc_versions.yml (read by MultiQC into its "Software versions" section)
"""
import argparse
import glob
import os


def parse(path):
    """versions.yml as written by the modules: '"PROCESS":' then indented 'tool: version' lines."""
    out, current = {}, None
    for line in open(path):
        if not line.strip():
            continue
        if not line.startswith((" ", "\t")):
            current = line.strip().rstrip(":").strip('"').split(":")[-1]   # WORKFLOW:FASTQC -> FASTQC
            out.setdefault(current, {})
        elif current is not None and ":" in line:
            k, v = line.strip().split(":", 1)
            out[current][k.strip()] = v.strip().strip('"') or "unknown"
    return out


def q(v):
    return '"' + str(v).replace('"', "'") + '"'


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--dir", required=True)
    p.add_argument("--pipeline-version", required=True)
    p.add_argument("--nextflow-version", required=True)
    p.add_argument("--profile", default="")
    a = p.parse_args()

    steps = {}
    for f in sorted(glob.glob(os.path.join(a.dir, "*.yml"))):
        for proc, tools in parse(f).items():
            steps.setdefault(proc, {}).update(tools)

    lines = ["Workflow:", f"  autoshotgun: {q(a.pipeline_version)}", f"  Nextflow: {q(a.nextflow_version)}"]
    if a.profile:
        lines.append(f"  profile: {q(a.profile)}")
    for proc in sorted(steps):
        lines.append(f"{proc}:")
        for tool in sorted(steps[proc]):
            lines.append(f"  {tool}: {q(steps[proc][tool])}")
    text = "\n".join(lines) + "\n"
    open("software_versions.yml", "w").write(text)
    open("software_versions_mqc_versions.yml", "w").write(text)
    print(f"{len(steps)} steps, {sum(len(t) for t in steps.values())} tool versions")


if __name__ == "__main__":
    main()
