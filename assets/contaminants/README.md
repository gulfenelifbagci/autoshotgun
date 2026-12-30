# Contaminant sequences shipped with the pipeline

## phix174.fa

PhiX174 (NCBI `NC_001422.1`, 5386 bp), the control library Illumina adds to most
sequencing runs. It is not part of the sample, so its reads are removed before
assembly; left in, they produce a spurious contig and a spurious viral call.

| | |
|---|---|
| Accession | NC_001422.1 |
| Length | 5386 bp |
| GC | 44.77 % |
| md5 of the sequence (uppercase, no header, no line breaks) | `bb9dae7b38a25a45dae8e3179d7c4241` |
| Taken from | the `resources/phix174_ill.ref.fa.gz` file distributed with BBMap |

Removal is switched off with `--skip_phix`. Further contaminants (other spike-ins,
a vector, an internal control) go in one FASTA given with `--contaminant_fasta`;
they are added to the same minimap2 index and removed in the same pass.

Only phage DNA that was *added by the sequencing process* is removed here. Phages
that are part of the community are kept: they carry resistance genes, prophages sit
inside bacterial genomes, and `card_hits.tsv` reports exactly which resistance genes
sit on a viral contig. geNomad labels those contigs instead of deleting them.
