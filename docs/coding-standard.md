# SlotShield SystemVerilog coding standard

Naming and file rules for `rtl/` and `verif/`. The why is in Coxswain design
1597 ("Naming rules"). The rules follow `Seiraiyu/fpga-llm`'s, which run on the
same RyuSim, so the two repos read alike.

## The `ss_` prefix

Every name we define at global scope (module, package, interface, class, macro,
DPI function, C file) carries the project prefix: `Ss` for RTL modules, `ss`
for RTL packages, `ss_` for verification code, `SS_` for macros. Module and
package names are global in a Libero or RyuSim compile, and the prefix keeps
ours apart from uvm-core's `uvm_*` and from Microchip's generated IP (`PF_PCIE`,
`PF_DDR4`, `PF_CCC`). The prefix was provisional in env 1. It is now the rule,
and every existing file already follows it.

## RTL (`rtl/`, and DUT-style modules in `verif/`)

Enforced by svlint ([`.svlint.toml`](../.svlint.toml); job `lint-sv`).

| Thing | Rule | Example |
|-------|------|---------|
| Module | `Ss` + UpperCamelCase; one per file; file named as the module (checked by review: svlint's rule is off, dalance/svlint #293) | `SsKeccakRound` in `SsKeccakRound.sv` |
| Package | `ss` + UpperCamelCase + `Pkg`; one per file; file named as the package (checked by review: svlint's rule is off, it fires on every `import`; ss 3.A) | `ssMlkemPkg` in `ssMlkemPkg.sv` |
| Ports | `i_` input, `o_` output, `io_` inout; ANSI style; `input var`/`output var logic` | `i_valid`, `o_ready` |
| Clock and reset | `i_clk`; active-low asynchronous reset `i_rst_n` | |
| Active-low signals | end in `_n` | `i_rst_n` |
| Instances | `u_` | `u_round` |
| Generate blocks | always labelled, `l_` | `l_lane` |
| Parameters, localparams | UPPER_SNAKE, explicit type, a default value | `parameter int unsigned LANES = 4` |
| Functions | `automatic`; short lower-case name, or `f_` + name | `f_barrett` |
| Genvars | 1–3 lower-case letters, declared in the loop | `for (genvar gi = 0; ...)` |
| Interfaces | none: ports are plain signals | |
| Processes | `always_ff`, `always_comb`, `always_latch` only; nonblocking in `always_ff`, blocking in `always_comb`; event lists use `,`, not `or` | `always_ff @(posedge i_clk, negedge i_rst_n)` |
| `if` | every `if` has an `else`, even one that holds the value | `else o_count <= o_count;` |
| `case` | always a `default` | |
| Files | start with `` `default_nettype none `` and end with `` `default_nettype wire `` | |

Testbench constructs (classes, tasks, properties, sequences, checkers) don't
belong in RTL. svlint forbids them there.

**Lint waivers.** One is allowed by this standard: a RAM's write enable is written as the inference template `if (we) mem[a] <= d;` with no `else`, inside `/* svlint off explicit_if_else */ … /* svlint on explicit_if_else */`. An `else` that rewrote the old value would add a read port and stop Libero inferring a RAM. It is used in `rtl/poly/SsPolyRam.sv` (design 1629, plan ss 3.A decision 2). Any other waiver needs an approved design that names it and says why, and is then added here.

**Constant-time by construction (engine RTL):** no branch, FSM transition or
memory address depends on secret data. svlint can't check that. Reviewers do,
and ss 1's KAT env backs it with a latency check.

**Secret-carrying signals end in `_sec`** (design 1630; card-wide, Q2341).
- **What gets the suffix.** Any port, wire, register or function argument that can carry secret data has `_sec` in its name (`i_in_data_sec`, `state_sec_q`, `word_sec`). Everything else is public by declaration.
- **Where it may flow.** A `_sec` signal flows only into another `_sec` signal or a `_sec` output port. It never feeds an `if`, `case` or `?:` condition, an index, or a next-state equation. ANDing in a public mask (`word_sec & mask`) is allowed.

Review checks the rule with these greps over a block's RTL. Each must print nothing:

```sh
grep -nE '\b(if|case|unique|priority)\b[^;]*_sec' rtl/<block>/*.sv    # a secret in a condition
grep -nE '_sec[^;?]*\?' rtl/<block>/*.sv                               # a secret before a ?: select
grep -nE '\[[^]]*_sec[^]]*\]' rtl/<block>/*.sv                         # a secret as an index
grep -nE '^\s*(assign\s+)?[a-z_][a-z0-9_]*(_q|_d)?\s*(<=|=)[^;]*_sec' rtl/<block>/*.sv \
  | grep -vE '_sec(_q|_d)?\s*(<=|=)'                                   # a secret into a public name
```

The greps are a review aid, not a proof. They can't see a `_sec` net connected to an instance port, so a PR's constant-time review traces each of those by hand. A unit that is variable-time on public data by design says so in its header and carries no `_sec`: ss 3's SampleNTT is one, on ρ.

**The one declassification point** (design 1670, "Secrets and constant time"). PF_PCIE's AXI read data carries both DMA descriptors (public) and H2C payload (secret). `rtl/dma/SsDmaAxiMux.sv` assigns it to the public `o_desc_rdata`, masked to zero except on a valid R beat whose AXI ID (public) marks a descriptor fetch, so payload never reaches the public net. The channels read it only in their descriptor states. The fourth grep prints that line and nothing else in `rtl/dma/`. No other block may add one without an approved design that names it.

**The ML-KEM engine's two declassification points** (design 1738, "Constant time by construction", which names them). `rtl/mlkem/` has two, and the fourth grep there prints these two lines and nothing else (`ci/host/mlkem-ct-greps.sh`, job `mlkem-ct-greps`, checks it):
- **D1**, `rtl/mlkem/SsMlkemFrame.sv`: `hdr = i_tdata_sec & {64{hdr_beat}}`. The request's header beat is public by the job format's contract (magic, version, op, tag; the host never puts a secret there), and the mask zeroes every other beat, so payload never reaches `hdr`. The frame parser's control reads only `hdr`, beat counts and `tlast`.
- **D2**, `rtl/mlkem/SsMlkemHashIo.sv`: `xof_pub = i_out_data_sec & {64{is_sample}}`. During a SAMPLE micro-op the Keccak core squeezes SHAKE128(ρ ‖ j ‖ i), a function of the public ρ only, into ss 3's SampleNTT, which is variable-time on that public stream by design. The mask, set by the micro-op's public kind, zeroes the core's output during every other micro-op (CBD's and HASH's streams are secret and never reach `xof_pub`).

## Verification code (`verif/`)

Enforced by review. svlint doesn't lint testbenches.

| Thing | Rule | Example |
|-------|------|---------|
| Packages, classes, interfaces, bench modules | `ss_` + snake_case, matching uvm-core's own style | `ss_kat_pkg`, `ss_kat_scoreboard`, `ss_stream_if` |
| Role suffix | `_pkg`, `_if`, `_tb` (bench top), `_test`, `_seq`, `_item`, `_driver`, `_monitor`, `_agent`, `_env`, `_scoreboard` | `ss_kat_rand_seq` |
| Files | one package, interface or module per `.sv`; one class per `.svh`, `` `include``d by its package; file named as the unit | `ss_kat_scoreboard.svh` |
| Macros | `SS_` + UPPER_SNAKE | `` `SS_CHECK_EQ`` |
| C (golden model, DPI) | `ss_` + snake_case for files and exported functions | `ss_golden_mlkem768_keygen` |
| Plusargs | lower-case words with `_` | `+kat_rand=64` |

## Jobs and directories

- **Jobs** in `ci/jobs.toml`: kebab-case `<area>-<scenario>` (`plain-smoke`,
  `uvm-smoke`). A negative job starts `neg-`. A sim job's name carries its
  `+test=`/`+UVM_TESTNAME=` scenario, since there is one job per scenario.
- **Directories:** lower-case, one block per directory, with the same block name
  under `rtl/` and `verif/` (`rtl/keccak/` and `verif/keccak/`).

## Every file

Starts with its SPDX header ([`CONTRIBUTING.md`](../CONTRIBUTING.md), "Licence
headers"), then a comment saying what the file is and which design it comes
from.

## Not covered here

C style for `sw/` (set by ss 6 and ss 8).
