# sw

Host software for the card.

| Path | Holds | Licence |
|------|-------|---------|
| `driver/` | the Linux kernel driver: PCIe probe, DMA rings, char device (ss 6) | `GPL-2.0-only OR Apache-2.0` |
| `lib/` | the userspace library that submits ML-KEM jobs (ss 6) | Apache-2.0 |
| `provider/` | the OpenSSL 3 provider that offloads ML-KEM-768 (ss 8) | Apache-2.0 |
| `bench/` | the ss 4 loopback bench tool `ssdma-loop` (VFIO), its unit tests and the bench host's root helper (plan 4.B) | Apache-2.0 |
| `include/` | headers shared by the driver, the library, ss 4's bench tool and ss 5's engine program: the generated register map and job format, and the driver's UAPI (plan 6.A) | `GPL-2.0-only OR Apache-2.0` |

Coding style is the kernel's in `driver/` (checked by `checkpatch.pl --strict` in `drv-build`) and
`docs/coding-standard.md`'s C rules elsewhere. Builds and tests run on Subaya: `sw-build` (`pr`) for
`lib/`, `prov-kat` and `prov-secrets` (`nightly`) for `provider/`, `drv-build` (`pr`) for `driver/`, `bench-build` (`pr`) for `bench/`.
