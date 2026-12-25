# sw/bench

The ss 4 loopback bench tool (design 1670, "Host access on bc2"; plan 4.B). It is a bench instrument, not the ss 6 library. ss 6 decides whether any of it moves into `sw/lib/`.

| File | What |
|---|---|
| `ssdma_loop.c` | `ssdma-loop`: owns the card through VFIO, moves packets host → card → host through the loopback FIFO, compares every byte, measures. Modes `sweep`, `throughput`, `rate`, `latency`, `all`, `red` (plan 4.B decision 11). The last line is `SSDMA_RESULT mode=... bytes=... errors=...` |
| `ssdma.h`, `ssdma.c` | the core: descriptors, rings, one loopback batch, against any BAR0 and arena |
| `ssdma_vfio.h`, `ssdma_vfio.c` | the kit through VFIO: BAR0 mapped, a DMA arena at IOVA `0x1000_0000` (below 4 GiB), bus mastering on |
| `ssdma_fake.h`, `ssdma_fake.c` | an in-memory model of the card for the unit tests and `--fake`. It follows design 1670's rules but not the RTL's timing |
| `ssdma_regs.h` | generated from `rtl/dma/ssDmaPkg.sv` by `gen_regs.py`; never edit it by hand |
| `ssdma_test.c` | the unit tests (`ssdma-test`) |
| `build.sh` | builds both with `cc -std=c11 -O2 -Wall -Wextra -Werror` |
| `run-loopback.sh` | the script a Subaya bench run executes on bc2 (plan 4.C) |
| `root/ss-pcie-helper` | the root helper (four verbs) and its fake-sysfs test |

## Checks

`bench-build` (host lane, `pr`; `ci/host/bench-build.sh`) does five things on every PR:
1. regenerates `ssdma_regs.h` and compares it with the committed copy;
2. builds with `-Werror`;
3. runs `ssdma-test`;
4. runs `ssdma-loop --fake` in `all` and `red` modes;
5. runs the helper's test.

No hardware is involved. The VFIO path first runs on the kit in plan 4.C.

## Bench prerequisites on bc2 (David, one-time, sudo; design 1670 phase 6, plan 4.C)

1. **The helper.** Install it root-owned and add one sudoers line, so the bench user can run that one path:

       sudo install -o root -g root -m 0755 sw/bench/root/ss-pcie-helper /usr/local/sbin/ss-pcie-helper
       echo 'stonelyd ALL=(root) NOPASSWD: /usr/local/sbin/ss-pcie-helper' | sudo tee /etc/sudoers.d/ss-pcie-helper
       sudo chmod 0440 /etc/sudoers.d/ss-pcie-helper && sudo visudo -c

2. **The memlock limit.** VFIO pins the DMA arena (64 MiB by default) against the caller's `RLIMIT_MEMLOCK`, and Ubuntu's default is 8 MiB. `ssdma-loop` checks it first and names this fix.
   - Raise it for the bench user: `/etc/security/limits.d/ss-bench.conf` with `stonelyd - memlock 262144` (KiB, i.e. 256 MiB).
   - If Subaya's bench runner starts scripts from a systemd service rather than a login session, set `LimitMEMLOCK=256M` in that unit instead. Which applies is found out on the first bench run.
3. **The IOMMU group.** After the first enumeration, our device must be alone in its group: `ls /sys/bus/pci/devices/<bdf>/iommu_group/devices`. `ss-pcie-helper bind` refuses otherwise. Bring that back as a finding before going further.

## Reprogramming

Reprogramming drops the PCIe link. Subaya's bench runs have no step before programming (subaya-platform #<n>, Task 11), so a reprogram takes two runs: a script-only run that calls `sudo -n /usr/local/sbin/ss-pcie-helper remove`, then the programming run with `run-loopback.sh`, which rescans. The first enumeration after the kit is put on its riser is a cold boot of bc2 instead (design 1670).
