#!/usr/bin/env python3
"""assets/params_example.yaml must list every parameter of nextflow.config, with the default value
(paths and the study name excepted), so the file is the one place where a run is set. Decimals must be quoted:
unquoted, YAML gives Nextflow another number type than the default, and -resume would run those steps again
although the value is the same. Used in CI.

    python3 tests/check_params_example.py        # from the pipeline folder
"""
import re, sys

NOT_IN_FILE = {'outdir', 'help', 'max_cpus', 'max_memory', 'max_time'}   # not user settings / profile-dependent
YOURS = {'input', 'study', 'host_fasta'}                                   # paths and names the user fills in

cfg = open('nextflow.config').read()
block = cfg.split('params {', 1)[1].split('\n}', 1)[0]
defaults = {}
for line in block.splitlines():
    m = re.match(r"\s*(\w+)\s*=\s*(.+?)\s*(//.*)?$", line)
    if m:
        defaults[m.group(1)] = m.group(2).strip().strip("'\"")

example, raw = {}, {}
for line in open('assets/params_example.yaml'):
    m = re.match(r"^(\w+):\s*(.*?)\s*(#.*)?$", line)
    if m:
        raw[m.group(1)] = m.group(2).strip()
        example[m.group(1)] = m.group(2).strip().strip("'\"")

def same(a, b):
    try:
        return float(a) == float(b)
    except ValueError:
        return a == b

errors = []
for k, v in defaults.items():
    if k in NOT_IN_FILE:
        if k in example:
            errors.append(f'{k}: should not be in the example (it overrides the profile)')
        continue
    if k not in example:
        errors.append(f'{k}: missing from assets/params_example.yaml')
    elif k not in YOURS and not k.endswith('_db') and v != 'null' and not same(example[k], v):
        errors.append(f'{k}: example has {example[k]!r}, default is {v!r}')
for k, r in raw.items():
    if re.fullmatch(r"[0-9]*\.[0-9]+([eE][-+]?[0-9]+)?|[0-9]+[eE][-+]?[0-9]+", r):
        errors.append(f'{k}: write the decimal {r} in quotes ("{r}"), as the default has it')
for k in example:
    if k not in defaults:
        errors.append(f'{k}: in the example but not a parameter of nextflow.config')
print('\n'.join(errors) if errors else f'ok: {len(example)} parameters, defaults match')
sys.exit(1 if errors else 0)
