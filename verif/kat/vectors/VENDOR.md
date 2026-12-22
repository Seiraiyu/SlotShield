# NIST ACVP ML-KEM-768 test vectors

These are the known-answer vectors every SlotShield ML-KEM check runs against (design 1595). They are data, not code or RTL, and verification-only: none of this reaches the bitstream, the driver or the provider.

## Source

| | |
|---|---|
| Publisher | National Institute of Standards and Technology (NIST) |
| Repository | https://github.com/usnistgov/ACVP-Server |
| Commit | `3adf0837732eab0f801b387692b2db2166687208` (`master`, 2026-12-21, "Changes from the v1.1.0.44 xofDRBG and ML-KEM decap hotfixes") |
| Fetched | 2026-12-22 |
| Standard | FIPS 203, Module-Lattice-Based Key-Encapsulation Mechanism Standard (August 2024) |

**Why this commit and not the v1.1.0.44 release (`c719d09b`, 2026-12-01):**
- The commit after the release regenerated every test case of `ML-KEM-encapDecap-FIPS203-tr1`, and its title calls that an ML-KEM decapsulation hotfix.
- The `keyGen` and FIPS203 `encapDecap` files are byte-identical at both commits.

So pinning the release would mean testing against tr1 vectors NIST has since replaced.

**Why ACVP:** it is how NIST validates FIPS 203 implementations. The older `PQCkemKAT_*.rsp` files are for pre-standard round-3 Kyber, which a correct ML-KEM fails.

## Files read (all `gen-val/json-files/<dir>/internalProjection.json`)

| Directory | sha256 |
|---|---|
| `ML-KEM-keyGen-FIPS203` | `1708c2d54d17a53577cd56694c002ef7a6687baaf05d567a077fee770a56d713` |
| `ML-KEM-encapDecap-FIPS203` | `42d4cf0816c9998fd43259ffd28773944be096a94dff2140346fa3f6de75f055` |
| `ML-KEM-encapDecap-FIPS203-tr1` | `3458d9c7418d450bda9a739453c3d2cfcb420998892d35dde1777ddcf2febbcd` |

The upstream JSON isn't committed: it is about 4.5 MB, mostly ML-KEM-512/1024. The commit and the sha256s identify it exactly.

## ML-KEM-768 cases

| Our file | ACVP function | Groups (revision, tgId, keyFormat: cases) | Cases |
|---|---|---|---|
| `mlkem768_keygen.hex` | keyGen | FIPS203 tg2: 25 | 25 |
| `mlkem768_encaps.hex` | encapsulation | FIPS203 tg2: 25; FIPS203-tr1 tg8: 25 | 50 |
| `mlkem768_decaps.hex` | decapsulation | FIPS203 tg5: 10; FIPS203-tr1 tg3 seed: 15; FIPS203-tr1 tg4 expanded: 27 | 52 |
| `mlkem768_ekcheck.hex` | encapsulationKeyCheck | FIPS203 tg10: 10; FIPS203-tr1 tg11: 10 | 20 |
| `mlkem768_dkcheck.hex` | decapsulationKeyCheck | FIPS203 tg9: 10; FIPS203-tr1 tg14 expanded: 10 | 20 |

That is 167 cases. "All NIST FIPS 203 KATs" (proposal §5.4) means exactly this set, the ML-KEM-768 cases (David, design 1595 Q2285). To recount them from an upstream file:

    jq '[.testGroups[] | select(.parameterSet=="ML-KEM-768")
         | {tgId, function: (.function // "keyGen"), keyFormat, n: (.tests|length)}]' internalProjection.json

## Licence

NIST's notice, kept intact in `NOTICE-NIST.txt`. NIST-developed software "is not subject to copyright protection within the United States". It may be used, copied, modified and distributed, provided that:
- the notice is kept;
- modified works carry the date and nature of the change (below);
- NIST is acknowledged as the source.

For the §8 disclosure: "NIST ACVP-Server ML-KEM test vectors (public domain in the US under NIST's notice), ML-KEM-768 subset, converted; commit 3adf0837."

## What we changed

On 2026-12-22, `verif/kat/tools/acvp2hex.py` made these changes:
- **Kept** only the `ML-KEM-768` test groups.
- **Dropped** the JSON structure and the fields our checks don't use (`deferred`, `reason`, and `ek` where the record doesn't need it). `reason` stays in the `//` comment before each record.
- **Converted** what's left into fixed-length binary records written as hex, one file per ACVP function, with a header and a trailer. The format is in the converter's docstring.

No input or expected value was altered.
