#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 The SlotShield authors
# SPDX-License-Identifier: Apache-2.0
"""gen_regs.py: sw/include/ssdma_regs.h from rtl/dma/ssDmaPkg.sv (design 1670, "Components": the host
tool takes its numbers from the package; design 1765, "Shared headers": one copy for the bench, the
driver and the library). Usage:

    python3 sw/include/gen_regs.py rtl/dma/ssDmaPkg.sv > sw/include/ssdma_regs.h

Every `localparam` becomes SSDMA_<NAME>. The BAR0 indices also get byte offsets, SSDMA_OFF_<NAME>:
R_* are word indices (x8), R_*_BLK are index[8:3] (x64), C_* are index[2:0] within a block (x8).
ci/host/bench-build.sh reruns it and fails if the committed header differs. The header is
GPL-2.0-only OR Apache-2.0 so the kernel module can include it. Stdlib only."""
import re
import sys

LOCALPARAM = re.compile(
    r"^\s*localparam\s+(?:int\s+unsigned|bit\s*\[\d+:0\])\s+([A-Z][A-Z0-9_]*)\s*=\s*([^;]+);")


def value(text):
    t = text.strip().replace("_", "")
    m = re.fullmatch(r"(\d+)'([hdb])([0-9a-fA-F]+)", t)
    if m:
        return int(m.group(3), {"h": 16, "d": 10, "b": 2}[m.group(2)])
    if re.fullmatch(r"\d+", t):
        return int(t)
    raise SystemExit(f"gen_regs: cannot read the value {text.strip()!r}")


def main(path):
    # The header's own licence lines, as text to print (REUSE-IgnoreStart)
    out = [
        "/* SPDX-FileCopyrightText: 2026 The SlotShield authors */",
        "/* SPDX-License-Identifier: GPL-2.0-only OR Apache-2.0 */",
        "/* ssdma_regs.h: generated from rtl/dma/ssDmaPkg.sv by sw/include/gen_regs.py. Do not edit:",
        "   bench-build fails when it differs from a fresh run. */",
        "#ifndef SSDMA_REGS_H",
        "#define SSDMA_REGS_H",
        "",
    ]
    # (REUSE-IgnoreEnd)
    names = 0
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = LOCALPARAM.match(line)
            if not m:
                continue
            name, v = m.group(1), value(m.group(2))
            out.append(f"#define SSDMA_{name} 0x{v:x}ULL")
            if name.startswith("R_") and name.endswith("_BLK"):
                out.append(f"#define SSDMA_OFF_{name} 0x{v * 64:03x}u")
            elif name.startswith(("R_", "C_")):
                out.append(f"#define SSDMA_OFF_{name} 0x{v * 8:03x}u")
            names += 1
    if names == 0:
        raise SystemExit(f"gen_regs: no localparam in {path}")
    out += ["", "#endif", ""]
    sys.stdout.write("\n".join(out))


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: gen_regs.py <ssDmaPkg.sv>")
    main(sys.argv[1])
