# Contributing

## Repository layout

```
main.nf                         entry point: --help, samplesheet draft from a folder, samplesheet checks, then AUTOSHOTGUN
workflows/
  autoshotgun.nf                the whole pipeline: calls the subworkflows in order, collects versions / MultiQC / summary files
subworkflows/local/
  read_preparation.nf           join runs, FastQC ×3, Trimmomatic, host removal
  read_profiling.nf             MetaPhlAn, HUMAnN
  assembly.nf                   metaSPAdes, metaQUAST, contigs ≥ 2 kb
  binning.nf                    Bowtie2 coverage, MetaBAT2, MaxBin2, CONCOCT, DAS Tool
  mag_analysis.nf               CheckM2, MIMAG tiers, GTDB-Tk, dRep, CoverM, tree, AMRFinderPlus, dbCAN
  contig_annotation.nf          Prodigal on all contigs, CARD search, geNomad
  utils_autoshotgun.nf          plain functions: samplesheet reading, --help, step plan
modules/local/<tool>.nf         one process per tool: container, conda, script, stub
bin/                            Python helpers called by modules (on PATH inside every task)
conf/                           test.config, test_stub.config, truba.config
assets/                         example samplesheet and parameter file, MultiQC config, NO_FILE placeholder
docs/                           user documentation
tests/data/                     small real test data (made by tests/make_test_data.py)
tests/stub/                     empty files for the stub run
truba/                          run_on_debug.sh
.github/workflows/ci.yml        lint, stub run, real test
```

**How the pieces fit.** `main.nf` checks the input and calls `AUTOSHOTGUN`. Each subworkflow takes channels, runs its modules and emits its main result plus three side channels:

| emit | collected into | |
|---|---|---|
| `versions` | `SOFTWARE_VERSIONS` | every module writes a `versions.yml` |
| `mqc` | `MULTIQC` | files MultiQC reads (FastQC zips, tool logs, custom tables) |
| `summary` | `SUMMARY` | tables that `bin/summarize.py` joins into `summary/*.tsv` |

A subworkflow decides inside itself which optional steps run (by database parameter); `workflows/autoshotgun.nf` decides which subworkflows run.

## Adding a step

1. **Module:** `modules/local/<tool>.nf`, modelled on an existing one:
   - a `label` for its resources (`process_single` … `process_high_memory`, see [docs/resources.md](docs/resources.md#requests-per-step)),
   - a `publishDir` under the right output folder,
   - a pinned `conda` line and a pinned `container` (Singularity and Docker image),
   - a `versions.yml` written as `"${task.process}":` followed by `tool: version`,
   - a `stub:` block that creates empty output files with the same names, so the stub run covers it.
2. **Subworkflow:** include the module in the subworkflow of its stage and add its outputs to `versions`, `mqc` and `summary` as needed. A step that needs a database runs only when the database is given (`if (params.<tool>_db) { ... }`).
3. **Parameters:** add the default to `nextflow.config`, the database to `stepPlan()` in `utils_autoshotgun.nf` (so the log lists it when skipped), to `helpMessage()`, and to `tests/stub/db/` and `conf/test_stub.config`.
4. **Docs:** [usage.md](docs/usage.md) (parameter), [databases.md](docs/databases.md) (download), [output.md](docs/output.md) (files), [methods.md](docs/methods.md) (setting and why, methods paragraph), [CITATIONS.md](CITATIONS.md), and a line in [CHANGELOG.md](CHANGELOG.md).
5. **Tests:** run the three tests below.

## Tests

| | what it checks | command | time |
|---|---|---|---|
| lint | Nextflow strict syntax | `nextflow lint .` | seconds |
| stub | every step and channel, no tools or databases | `nextflow run main.nf -profile test_stub -stub` | ~20 s |
| test | real tools on a small mock community: 3 genomes + host, 3 samples, one of them in two runs | `nextflow run main.nf -profile test,docker` | minutes |

All three run in GitHub Actions on every push and pull request ([.github/workflows/ci.yml](.github/workflows/ci.yml)): lint and stub on Nextflow 25.10.4 and 26.10.7, the real test on 25.10.4. Database steps (MetaPhlAn, HUMAnN, CheckM2, GTDB-Tk, AMRFinderPlus, CARD, geNomad, dbCAN) are covered by the stub run only; test them on real data before a release.

## Conventions

- **Fixed defaults.** Analysis settings are parameters with a documented reason ([methods.md](docs/methods.md#settings-used-in-every-run)). A change of default is a change of results: say so in the changelog.
- **Pinned versions.** Every tool version is pinned in its module, both for conda and for the container.
- **Errors a user can act on.** An error message says what is wrong, where (sample, line, file) and what to do.
- **Changelog.** Every change that a user would notice gets a line under "Unreleased" in [CHANGELOG.md](CHANGELOG.md).
- **Branches and pull requests.** Work on a branch, open a pull request to `main`, and let CI pass before merging.
