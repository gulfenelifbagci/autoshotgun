# Test data

Made by `tests/make_test_data.py` (seed 42): simulated 2 x 150 bp reads from

- NC_000908.2 Mycoplasmoides_genitalium_G37
- NC_002528.1 Buchnera_aphidicola_APS
- NC_002162.1 Ureaplasma_parvum_serovar3
- host: NC_012920.1 Homo_sapiens_chrM (5% of pairs)

Coverage per sample:

| sample | Mycoplasmoides_genitalium_G37 | Buchnera_aphidicola_APS | Ureaplasma_parvum_serovar3 |
|---|---|---|---|
| T1 | 20x | 6x | 12x |
| T2 | 8x | 18x | 6x |
| T3 | 12x | 10x | 20x |

Sample T1 is split into two runs (run1, run2) to test joining.
