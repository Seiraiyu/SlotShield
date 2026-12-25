# Security policy

SlotShield is a prototype built for the Microchip PolarFire FPGA Design Contest
2026. It has no supported releases, and it isn't meant to protect real traffic.
We still want to hear about security problems.

## Reporting a problem

Please report a vulnerability privately, through GitHub's private vulnerability
reporting: this repository's **Security** tab, then **Report a vulnerability**.
Don't open a public issue for it. The authors listed in [`AUTHORS`](AUTHORS)
read every report.

## In scope

- The engine RTL's constant-time property: no branch, FSM transition or memory
  address may depend on secret data (`CONTRIBUTING.md`, "Constant-time by
  construction").
- ML-KEM-768 results that differ from FIPS 203.
- The Linux driver (`sw/driver/`) and the OpenSSL provider (`sw/provider/`),
  once they exist.
- Secrets, keys or licence material published in this repository or its
  history.

Physical attacks on the board (power or electromagnetic analysis, fault
injection) are out of scope for this prototype.
