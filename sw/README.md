# sw

Host software for the card.

| Path | Holds | Licence |
|------|-------|---------|
| `driver/` | the Linux kernel driver: PCIe probe, DMA rings, char device (ss 6) | `GPL-2.0-only OR Apache-2.0` |
| `lib/` | the userspace library that submits ML-KEM jobs (ss 6) | Apache-2.0 |
| `provider/` | the OpenSSL 3 provider that offloads ML-KEM-768 (ss 8) | Apache-2.0 |
| `bench/` | the ss 4 loopback bench tool `ssdma-loop` (VFIO), its unit tests and the bench host's root helper (plan 4.B) | Apache-2.0 |

Coding style and the build and lint jobs for each are set by the stage that
writes it. Builds and lints run on Subaya like everything else.
