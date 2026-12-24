# uvm-core (vendored, unmodified)

Accellera's UVM reference library, IEEE 1800.2-2020, used only by SlotShield's
UVM testbenches on RyuSim. It is verification code and never goes into the
bitstream, so it isn't third-party RTL under contest rule §10. It is
third-party OSS that the §8 disclosure must name.

| Field | Value |
|---|---|
| Upstream | https://github.com/accellera-official/uvm-core |
| Tag | 2020.3.1 |
| Commit | 78c06547a2a0a29b3dc9dcafae62b75b2ff61544 |
| Tarball | https://github.com/accellera-official/uvm-core/archive/refs/tags/2020.3.1.tar.gz |
| Tarball sha256 | f55bdbc02cc500d4a2f41b31bad127653289eb2073f806ce156fb82662b362b8 |
| Tree sha256 | bb6645be9184ea026de0a61af12bcf40ce57b78e4fe9e718efe1cf3c387049b6: `find src -type f \| LC_ALL=C sort \| xargs sha256sum \| sha256sum` in this directory |
| Licence | Apache-2.0 (`LICENSE.txt`, `NOTICE.txt`, kept as shipped) |
| Vendored | 2026-12-21, env 1.B (design doc 1536, David's decision Q2168). On `main` since squash commit a81925f (PR #46); the vendoring-only commit is 96a924d, tag `evidence/uvm-core-vendor` |

What's here: upstream `src/`, `LICENSE.txt` and `NOTICE.txt`, byte for byte.
Upstream's `docs/`, `compat/` and the rest are left out. **Never edit these
files.** A RyuSim problem with them is a RyuSimAlt issue (CLAUDE.md), and a
newer uvm-core is a new vendoring commit with a new row here.

Why vendored: `ci/run` uploads with `git archive HEAD`, which leaves
submodules out, and the sim pod has no network to fetch from.

How it's built: RyuSim 2.4.0's `--uvm-dpi verif/third_party/uvm-core/src/dpi`
builds the DPI library from `src/dpi` with RyuSim's own VPI `uvm_hdl` backend
(RyuSimAlt#750). `ci/run` passes it from the `uvm_dpi` job key.
