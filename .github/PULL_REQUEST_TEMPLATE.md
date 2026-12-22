## What this changes

<!-- one or two sentences; link the issue if there is one -->

## Checklist

- [ ] `nextflow lint .` passes
- [ ] `nextflow run main.nf -profile test_stub -stub` passes
- [ ] `nextflow run main.nf -profile test,docker` (or singularity) passes, if tools or modules changed
- [ ] New or changed parameters are in `nextflow.config`, `helpMessage()` and `docs/usage.md`
- [ ] New outputs are in `docs/output.md`; new tools in `docs/methods.md` and `CITATIONS.md`
- [ ] A line in `CHANGELOG.md` under "Unreleased"
- [ ] If a default changed: the changelog says that results change
