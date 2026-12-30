# Databases

Download each database once into a shared folder, e.g. `/arf/scratch/$USER/db` on TRUBA.
Each command runs inside the same container or conda environment that the pipeline uses for that tool, so the database format matches the tool version.
A database that is not given skips its step.

| parameter | size | download |
|---|---|---|
| `--host_fasta` | 3 GB | Human: T2T-CHM13v2.0 or GRCh38 FASTA from NCBI (`.fa.gz` is fine). The pipeline builds the minimap2 index and saves it to `results/<study>/host_index/host.mmi`; pass that file in later runs. |
| `--metaphlan_db` | 20 GB | `metaphlan --install --index mpa_vJun23_CHOCOPhlAnSGB_202403 --bowtie2db db/metaphlan` |
| `--humann_nucleotide_db` | 16 GB | `humann_databases --download chocophlan full db/humann` → `db/humann/chocophlan` |
| `--humann_protein_db` | 20 GB | `humann_databases --download uniref uniref90_diamond db/humann` → `db/humann/uniref` |
| `--humann_utility_db` | 3 GB | `humann_databases --download utility_mapping full db/humann` → `db/humann/utility_mapping` |
| `--checkm2_db` | 3 GB | `checkm2 database --download --path db/checkm2` → pass the `.dmnd` file |
| `--gtdbtk_db` | 110 GB | the GTDB reference package for **this GTDB-Tk version (2.8.0)**: see the GTDB-Tk installation page for the matching release; unpack, pass the folder |
| `--amrfinder_db` | 0.3 GB | `amrfinder_update --database db/amrfinderplus` → pass `db/amrfinderplus/latest` |
| `--card_db` | 0.1 GB | `wget https://card.mcmaster.ca/latest/data -O card.tar.bz2 && mkdir db/card && tar -xjf card.tar.bz2 -C db/card` |
| `--genomad_db` | 1.4 GB | `genomad download-database db/` → `db/genomad_db` |
| `--dbcan_db` | 5 GB | `run_dbcan database --db_dir db/dbcan` (only with `--run_dbcan`) |
| `--eggnog_db` | ~50 GB | `download_eggnog_data.py --data_dir db/eggnog -y` (only with `--run_eggnog`). The folder holds `eggnog.db`, `eggnog.taxa.db` and the DIAMOND database. Check the free space first; this is the largest download after GTDB. |

**Needs no download:** PhiX174 ships with the pipeline (`assets/contaminants/phix174.fa`, 5.4 kb) and is removed by default. Further contaminants go in one FASTA given with `--contaminant_fasta`.

Record the release of each database in your methods. Releases come from:
- **In the run:** `pipeline_info/software_versions.yml` lists the CheckM2, GTDB, AMRFinderPlus and CARD releases.
- **Elsewhere:** the MetaPhlAn index name is the `--metaphlan_index` parameter.

## Example: all databases with Singularity on TRUBA

```bash
cd /arf/scratch/$USER && mkdir -p db
export NXF_SINGULARITY_CACHEDIR=/arf/scratch/$USER/nxf_cache/singularity
# the image URLs are the `container` lines of modules/local/<tool>.nf
singularity exec https://depot.galaxyproject.org/singularity/metaphlan:4.1.1--pyhdfd78af_0 \
    metaphlan --install --index mpa_vJun23_CHOCOPhlAnSGB_202403 --bowtie2db db/metaphlan
```
