#!/usr/bin/env python3
"""Collects the versions.yml of every task into:
  software_versions.yml              (pipeline_info/: one entry per step, tool: version)
  software_versions_mqc_versions.yml (read by MultiQC into its "Software versions" section)
"""
import argparse
import glob
import json
import os
import re

# a step header as the modules write it: "PROCESS": or "WORKFLOW:PROCESS":
HEADER = re.compile(r'^"?([A-Za-z0-9_]+(?::[A-Za-z0-9_]+)*)"?:\s*$')


def parse(path):
    """versions.yml as written by the modules: '"PROCESS":' then indented 'tool: version' lines.
    A tool that prints its version over several lines leaves unindented extra lines: they are skipped,
    not read as new steps (that broke MultiQC's YAML reader on TRUBA, Dec 2026)."""
    out, current = {}, None
    for line in open(path):
        if not line.strip():
            continue
        if not line.startswith((" ", "\t")):
            m = HEADER.match(line.strip())
            if m:
                current = m.group(1).split(":")[-1]   # WORKFLOW:FASTQC -> FASTQC
                out.setdefault(current, {})
            continue
        if current is not None and ":" in line:
            k, v = line.strip().split(":", 1)
            v = " ".join(v.split()).strip('"')
            # a tool name is one word (warnings printed by a version command are not)
            if re.fullmatch(r"[A-Za-z0-9_.+-]+", k.strip()) and k.strip() not in out[current]:
                out[current][k.strip()] = v or "unknown"
    return out


def q(v):
    # JSON string = valid YAML double-quoted string: backslashes, quotes and control characters are escaped
    # (a version text with "\\*" in it stopped MultiQC: "found unknown escape character", TRUBA, Dec 2026)
    return json.dumps(str(v), ensure_ascii=False)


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
        lines.append(f"{q(proc)}:")
        for tool in sorted(steps[proc]):
            lines.append(f"  {q(tool)}: {q(steps[proc][tool])}")
    text = "\n".join(lines) + "\n"
    open("software_versions.yml", "w").write(text)
    open("software_versions_mqc_versions.yml", "w").write(text)
    print(f"{len(steps)} steps, {sum(len(t) for t in steps.values())} tool versions")


if __name__ == "__main__":
    main()
