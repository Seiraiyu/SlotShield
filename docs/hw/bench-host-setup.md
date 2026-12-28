# Bench host setup: programming the Splash Kit from bc2

This is how the bench host `cox-worker-3` (hostname `bc2`) was set up to program and debug the PolarFire Splash Kit, and how to check that it works. Set up on 2026-12-20, verified the same day.

**Why this host exists:** builds run on Subaya (`cox-fpga-1`, through `ci/run` / `suya`). The board, though, is physically attached here. bc2 programs the `.job` files Subaya produces, reads the board's console, and later hosts the PCIe driver work. It has Libero installed for its programming tools only. **Never build here:** every synthesis and P&R goes through Subaya (CLAUDE.md, Toolchain and CI). bc2 also has no Libero licence, and programming doesn't need one.

**Why it took workarounds:** bc2 runs **Ubuntu 26.04**. Libero SoC 2026.1 supports Ubuntu 20/22/24 and RHEL, and both its installer and its launcher assume those. Everything below works on 26.04 without changing system libraries; the workarounds live in user space.

## The board

| Item | Value |
|------|-------|
| FPGA | MPF300T-1FCG484E (package marking MPF300T FCG484 -1, date code 2247). JTAG IDCODE `5F8131CF` |
| Programmer | Embedded FlashPro5 on the kit's mini-USB J1: USB `1514:2008`, an FTDI FT4232H. FlashPro Express names it `E2008FAH8W` |
| Serial | `/dev/ttyUSB0` = `/dev/serial/by-id/usb-Microsemi_Embedded_FlashPro5_008FAH8W-if02-port0`: FT4232H **channel C** (USB interface 2, `ftdi_sio`), group `dialout`. It is the **FPGA's UART**: schematic sheet 20 wires CD0 (TXD) → `FTDI_UART1_TXD` → FPGA R5 and CD1 (RXD) ← `FTDI_UART1_RXD` ← FPGA R4 (sheet 8). Channel A is the FlashPro JTAG, B is unused, and D goes to the SmartFusion2 power monitor (sheet 20, K12/K16), so the 2026-12-20 guess that this was the power monitor was wrong. Silent with the factory image, which doesn't drive these pins; the env 2 bring-up image prints `SLOTSHIELD BRINGUP v1` here at 115200 8N1, then `count XXXXXXXX build YYYYYYYY` every second (the count moves while the fabric runs; the build id is the first 8 hex digits of the commit the image was built from, set by Subaya's `commit_generic`, or `DEADBEEF` for an image built without it, such as build 796; see ci/README "2.C results") |
| Power | 12 V jack J2, switch SW1. No hot-swap on the PCIe edge or programming headers (UG0786 §10.1) |

Kit documentation: the Coxswain file set `polarfire-splash-docs`.

## Setup steps (run once, needs sudo)

1. **Groups.** `sudo usermod -aG dialout stonelyd`. `plugdev` was already there. Log in again, or restart the cox worker, for it to take effect.

2. **Prerequisite packages.** Libero's `req_to_install.sh` (in the install root) targets Ubuntu 24.04. On 26.04, four of its names don't exist:

   | 24.04 name | On 26.04 |
   |------------|----------|
   | `libglapi-mesa`, `libglapi-mesa:i386` | `mesa-libgallium`, `mesa-libgallium:i386` |
   | `libflac12t64` | `libflac14` |
   | `libpcre3` | removed from Ubuntu; skipped, nothing has needed it yet |
   | `libcanberra-gtk-module:i386` | skipped (a GTK sound plugin) |

   apt renames others by itself (`*t64` packages, `libfreetype-dev`). Run the script once for its `dpkg --add-architecture i386`. Then install its list with the substitutions above, plus **`libxcb-cursor0`**, which the installer's launcher needs and the script doesn't list.

3. **Installer files.** From the offline installer folder (on `cox-fpga-1` it is root-only, under Subaya's staging area), copy `Libero_SoC_2026.1_offline_lin.bin` plus `2026.1.0.17{libero.soc,smarthls,program.debug,rps}.7z`, about 14 GB. The installer always selects **Libero_SoC and SmartHLS**: naming `Program_Debug` adds to the defaults instead of replacing them. So a programming-only install isn't possible with this installer, and their archives must be present.

4. **The installer's own missing library.** `Libero_SoC_2026.1_offline_lin.bin` links `libpng15.so.15`, which Ubuntu doesn't ship. Copy Libero's bundled one (`Libero_SoC/Designer/lib64/libpng15.so.15` from any existing install) to `~/libero-pd/lib/`, and pass it through sudo with `env`, because sudo strips `LD_LIBRARY_PATH`.

5. **Install** (about 38 GB, roughly 4 minutes):

   ```bash
   cd ~/libero-pd
   sudo env LD_LIBRARY_PATH=$HOME/libero-pd/lib ./Libero_SoC_2026.1_offline_lin.bin --cp $HOME/libero-cache \
     --root /opt/microchip/Libero_SoC_2026.1 \
     --accept-licenses --accept-messages \
     --confirm-command install \
     CommonDir=/usr/local/microchip/common
   ```

   `--no-shortcuts`, which Microchip's guide documents, is rejected as an unknown option. Subaya's install used the variable `LINUX_NO_SHORTCUTS=true` instead. On 26.04 the install log ends `check linux status code: 110`. That only means "unsupported Ubuntu version" (`check_linux_req.sh` knows 20/22/24); the install itself reports `STATUS: Success`.

6. **libxml2 for FlashPro Express and SmartDebug.** `FPExpress_bin` and `sdebug_bin` link `libxml2.so.2`. Ubuntu 26.04 ships only `libxml2.so.16`, which has a different ABI, so a symlink won't do. Copy Ubuntu 24.04's `libxml2.so.2` (2.9.14) and the ICU 74 it needs (`libicuuc.so.74`, `libicudata.so.74`; 26.04 has ICU 78) into **`~/libero-compat/`**. `fpga/prog/fpexpress` puts that folder on the library path for FlashPro Express only.

7. **udev rule**, so the FlashPro5 works without root. Libero 2026.1 ships no `udev_install` script, so write the rule by hand:

   ```
   # /etc/udev/rules.d/70-microchip.rules
   SUBSYSTEM=="usb", ATTR{idVendor}=="1514", ATTR{idProduct}=="2008", MODE="0660", GROUP="plugdev"
   ```

   Then `sudo udevadm control --reload-rules && sudo udevadm trigger`, and replug the USB cable. The device node (`/dev/bus/usb/003/NNN`) should read `root plugdev crw-rw----`.

### After a USB replug (env 2.C Task 9, 2026-12-24): a second rule overrides this one

David replugged J1 at 01:46Z. Afterwards:
- the serial link and `ttyUSB0` were as before;
- the image kept running (bench run 303, [record](runs/hw-303.md));
- **the FlashPro node came up `crw-rw-rw-` (0666), not 0660.**

The cause is `/etc/udev/rules.d/88-cyusb.rules`, created 2026-12-20 21:05, 38 minutes after `70-microchip.rules`. No package owns it, so it was most likely written by the Libero programming-tools install. Its one line:

```
KERNEL=="*", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="1514", MODE="666", TAG="cyusb_dev"
```

It sorts after `70-microchip.rules`, so its `MODE="666"` wins for every Microchip (1514) USB device. **The file itself is `-rw-rw-rw-` (0666)**, so any local user could rewrite a udev rule, and a `RUN+=` there runs as root.

**Decision (David, 2026-12-24 01:49Z): "just leave it".** The 0666 node and the world-writable rule are accepted as they are. It stays documented here so it remains known. If it's ever fixed (sudo): `chmod 0644` the file, change or delete its `MODE="666"`, then reload the rules and replug.

Right after the replug, `suya hw boards` read `jtag_missing` ("not on USB") for about 30 s, although the device was enumerated. Then it read `ready`.

## Running FlashPro Express

Always start it through **`fpga/prog/fpexpress`**, never through Libero's own `bin/FPExpress`. On 26.04, Libero's launcher puts its bundled RHEL `libstdc++` first (it trusts the system runtime only when `/etc/issue` says "Ubuntu 24"), and then the ICU 74 copy fails with `GLIBCXX_3.4.30 not found`. The wrapper skips that setup and sets the environment the launcher's Ubuntu 24 branch would. It runs headless (Qt `offscreen`).

FlashPro Express refuses programmer commands until a **project** is open, and a project is made from a `.job` file. A Subaya Libero build's `.job` is fetched as its `elf` artifact (subaya-platform #898 mislabels it `firmware.elf`):

```bash
suya build fetch <id> --kind elf -o design.job
```

## Checking the chain (programs nothing)

```bash
fpga/prog/fpexpress script:fpga/prog/scan-chain.tcl SCRIPT_ARGS:"$PWD/design.job $PWD/fpx-proj"
```

This pings the programmer and scans the JTAG chain. It never runs a programming action. Result on 2026-12-20, using Subaya build 577's `.job` (`libero-smoke`, sha256 `5e0b6764…7357ccccc`):

```
PROGRAMMERS: {E2008FAH8W FP5}
programmer 'E2008FAH8W' : Device 1: 5F8131CF Mfr: Microsemi Part: MPF300(T|TS|TL|TLS|TC)
programmer 'E2008FAH8W' : Scan and Check Chain PASSED.
```

`self_test_prg` fails with "connect to the Loopback Test Board". That test needs Microchip's separate loopback board, so it doesn't apply to an embedded FlashPro5.

## Programming through Subaya (the normal path)

Since subaya-platform #1044 (closed 2026-12-23), Subaya programs the kit itself. bc2 runs Subaya's bench runner `polarfire-bench-1`, which declares the board `splash-a`. `suya hw boards` (suya 0.42.0, 2026-12-23) shows it like this:

```
polarfire-bench-1	splash-a	MPF300T-1FCG484E	ready	FlashPro E2008FAH8W on USB (serial 008FAH8W); IDCODE 5F8131CF is checked before each PROGRAM	flashpro	listen-only
```

A run fetches the build's `.job`, scans the chain and checks the IDCODE, then runs PROGRAM and VERIFY with the same FlashPro Express as above (about 3 minutes each). After that it captures `/dev/ttyUSB0` and matches it against the run's patterns. The run form (coxswain, 2026-12-23):

```bash
suya hw run --runner polarfire-bench-1 --board splash-a --build <id> --program splash-a \
  --uart-expect '<regex>' --uart-timeout <s> --wait
suya hw fetch <run id> --out /tmp/hw-<run id>        # bench.log, program-splash-a.log, uart-splash-a.log
sh fpga/prog/uart-check /tmp/hw-<run id>/uart-splash-a.log <8-hex build> 30
```

- **Listen-only UART.** The board is `uart_listen_only`, so `--uart-send` is refused (subaya-platform #1082, open). Acceptance is what the image prints by itself: `fpga/prog/uart-check` wants 30 steady status lines carrying the build's commit after the last banner (David, plan 1661 Q2375). The echo and LED2-LED8 check wait for #1082.
- **A human at the bench.** Anyone may run a bench run, but a run that programs the board is ticked only after David or Tige confirms what they saw (CLAUDE.md "Approvals").
- **Records.** Every run gets a record in [`runs/`](runs/README.md).

**Factory image:** the JESD204B demo was overwritten by bench run 189 (2026-12-23), and restoring it is dropped (David, Q2376).

### Restarts after PROGRAM (env 2.C analysis)

**Why this matters:** every bench run's UART capture shows the bring-up image starting more than once. Acceptance has to hold whatever the cause, and later bench work (PCIe enumeration in ss 4, power measurement) needs to know when the fabric is really up after a bench run.

**What restarts the image.** `SsBringupCore` resets only while `DEVICE_INIT_DONE` (PF_INIT_MONITOR) is low, and after reset it prints `SLOTSHIELD BRINGUP v1` and counts from 0, one line a second. So every banner marks a device (re)initialisation, and a count tells how long that image had been running.

**The evidence** (times are local, UTC-5, from each run's `bench.log`):

| Run | PROGRAM | VERIFY | UART capture ([records](runs/README.md)) |
|---|---|---|---|
| [189](runs/hw-189.md) | 3 min 07 s, ended 23:28:50 | 3 min 01 s, ended 23:31:53 | banner, count 0-3, banner, count 0 (expects matched, capture ended) |
| [190](runs/hw-190.md) | 3 min 03 s, ended 23:38:20 | 2 min 59 s, ended 23:41:20 | count 0xAE-0xCB with no banner, banner, count 0, banner, count 0-0x1D |
| [294](runs/hw-294.md) | 3 min 14 s, ended 14:59:05 (next day) | 2 min 58 s, ended 15:02:04 | count 0xD642-0xD656 **build DEADBEEF**, banner, count 0 **build 861874E5**, banner, count 0 |
| [295](runs/hw-295.md) | 2 min 59 s, ended 15:06:09 | 2 min 52 s, ended 15:09:02 | count 0x2C-0x41 (294's image), banner, count 0, banner, count 0-0x1D, all build 861874E5 |

**Finding 1 (evidence): the capture holds the board's output from before PROGRAM.**
- **Run 294:** its first 21 lines are the *previous* image's (build 796, `DEADBEEF`). Their last count, 0xD656 = 54 870 s, is exactly the time from run 190's end (about 23:41:20) to run 294's PROGRAM start (14:59:05 − 3:14 = 14:55:51).
- **Run 190:** its first lines fit the same way. Run 189's image started at 23:31:53, and 0xCB = 203 s later is 23:35:16, which is run 190's PROGRAM start (23:38:20 − 3:04).
- **Run 295:** the same again. 294's image started at 15:02:04, and its last count before PROGRAM, 0x41 = 65 s, gives 15:03:09, against PROGRAM's start at 15:03:10 (15:06:09 − 2:59).
- **The capture opens when the run starts, not when the UART step starts.** Run 295 was created at 15:02:46 local, and its first line, 294's image at 0x2C = 44 s after 15:02:04, is 15:02:48. Listen-only run 296 started at 15:10:13, and its first count, 0x47 = 71 s after 295's VERIFY end (15:09:02), is 15:10:13.
- So the lines before a run's first banner are the old image's output between the run's start and PROGRAM stopping it. This was reported on subaya-platform [#1114](https://github.com/Seiraiyu/subaya-platform/issues/1114#issuecomment-8006950001).
- **The consequence:** a `--uart-fail` or `--uart-expect` pattern can match the previous image. Run 294 failed exactly so, on the plan's `--uart-fail 'build DEADBEEF'`.

**Finding 2: what happens around VERIFY.** Each hypothesis is marked with how far the evidence goes.
- **H1 (the remaining reading, inference):** VERIFY halts the fabric, and its exit re-initialises it. After PROGRAM the new image starts (first banner) and prints a few lines (189: 0-3; 190 and 294: only 0) before VERIFY puts the device into programming mode. Leaving VERIFY re-initialises it (second banner). It fits all three runs. The 3 minutes of dark LEDs David saw during run 189 fit one programming action, and the image ran for only a few seconds between PROGRAM and VERIFY.
- **H2 (refuted):** the fabric runs through VERIFY. Under H2, the lines before the first banner would be the new image counting through VERIFY. Run 294 shows they carry the *old* build id, and their counts match the old image's uptime to the second (Finding 1).
- **H3 (partly right):** stale bytes from before the run. Not from an earlier *session*, but from the same run's start (Finding 1). They explain the lines before the first banner, not the second banner.
- **H4 (not seen):** `DEVICE_INIT_DONE` drops for some other reason (power, a brown-out during programming current). Listen-only runs 296, 298 and 303 show the image running with no banner, 71 s, 135 s and 20 336 s after run 295's VERIFY, the last one across a USB replug. Each count equals the uptime, so the image doesn't restart on its own. The restarts come with PROGRAM/VERIFY.

**What would make H1 evidence rather than inference:** per-line timestamps (#1114), which would place the second banner at VERIFY's end, or a capture that starts only after VERIFY.

*This section replaces the first draft of the analysis (commit 861874e), which had H1 and H2 both open before run 294's evidence.*

**For acceptance:** `fpga/prog/uart-check` skips everything before the first banner and judges only what follows the *last* one: 30 steady lines with the right build. So it holds under all of this.

**Factory image:** the JESD204B demo was overwritten by bench run 189 (2026-12-23), and restoring it is dropped (David, Q2376).

## ss 4: David's window (plan 4.C, H1-H4, one sitting)

**Why:** design 1670's bench needs a narrow root helper, a memlock limit large enough for VFIO's pinned arena, and a first enumeration so the BIOS assigns BAR0. These are the only steps that need David's hands or sudo. Everything after them is a Subaya bench run with no one present (plan 4.C, decision 1).

**Already done before the sitting:** the loopback image is on the kit (bench run 310, plan 4.C R2), programmed over USB while the kit was still on its standoffs. The PolarFire keeps its image in flash through any power-off, so moving the kit doesn't lose it. That is why it can all be one sitting (coxswain's reorder of plan 4.C Tasks 6-8, 2026-12-26).

**The sitting takes bc2 down** (step 3), and with it every Coxswain session and the bench runner on it. Tell the coxswain before step 3; nothing may be mid-run on bc2 then.

**1. H2: the root helper and its one sudoers line** (design 1670, Q2397), from `main`, over SSH:

```sh
cd /home/stonelyd/.coxswain/repos/Seiraiyu/SlotShield && git fetch -q origin
git show origin/main:sw/bench/root/ss-pcie-helper > /tmp/ss-pcie-helper && sha256sum /tmp/ss-pcie-helper
#   must print 390a6d7a4f5027f4f5783743cf91058438cd20a8461ef26c0d94bc548fc7dcd2 (plan 4.C Task 8). Stop if not.
sudo install -o root -g root -m 0755 /tmp/ss-pcie-helper /usr/local/sbin/ss-pcie-helper
echo 'stonelyd ALL=(root) NOPASSWD: /usr/local/sbin/ss-pcie-helper' | sudo tee /etc/sudoers.d/ss-pcie-helper
sudo chmod 0440 /etc/sudoers.d/ss-pcie-helper && sudo visudo -c
```

**2. H3: memlock for the bench runner.** It is a systemd user service, so the limit is the user manager's (root) and then the runner unit's own (no root). Both take effect at the boot in step 4.

```sh
sudo mkdir -p /etc/systemd/system/user@1000.service.d
printf '[Service]\nLimitMEMLOCK=256M\n' | sudo tee /etc/systemd/system/user@1000.service.d/memlock.conf
mkdir -p ~/.config/systemd/user/subaya-runner-polarfire-bench-1.service.d
printf '[Service]\nLimitMEMLOCK=256M\n' > ~/.config/systemd/user/subaya-runner-polarfire-bench-1.service.d/memlock.conf
sudo systemctl daemon-reload && systemctl --user daemon-reload
sudo poweroff
```

**3. H1: the kit onto its PCIe riser** (physical; bc2 off, and the kit off too):
- Switch the kit off at SW1 before moving it. Neither PCIe nor the programming headers is hot-swappable (UG0786).
- Use a riser in bc2 that carries at least x4 lanes and the REFCLK. An x1 mining riser trains at x1 or not at all.
- The kit keeps its own 12 V supply (J2), with J4 on pins 1-2 as it is now, so it is not powered from the slot.
- The USB cable (J1, the embedded FlashPro5) stays connected to bc2. Any USB port does: the bench runner finds the board by the FlashPro's serial number (008FAH8W), and the udev rule matches by vendor and product, not by port.
- Note which slot and riser you used.

**4. H4: the first enumeration, a cold boot:**
- Switch the kit on first (SW1), then power bc2 on. The endpoint must be up before the BIOS scans the bus. The PolarFire is live at power-up, so a few seconds is plenty.
- The boot also starts the user manager with H3's limit. The runner and the Coxswain worker come back by themselves (linger).
- Tell the coxswain bc2 is back, with the slot and riser.

**As done (2026-12-26):** David has only x1 risers, so the kit went **directly into a bc2 slot, no riser**, still on its own 12 V supply (J2, J4 on 1-2), not slot power. Which slot is being settled from `lspci` (bench runs 311 and 312, `docs/hw/runs/hw-311-312.md`).

**Why slot power and the jack can't fight** (the kit's schematic, "12V EXTERNAL SUPPLY" page, via David): the two 12 V sources are diode-ORed. J2 goes through D2, and the slot's 12P0V_PCIE goes through D6 and D7 in series into 12P0V_IN. Neither back-feeds the other, and the jack normally carries the load because the slot path drops one more diode. Both go through U5, the switch SW1 drives (J4 on 1-2), so SW1 off powers the kit off even in a live slot. For ss 9's power measurement, this means the board's input power comes from the jack, not the slot, as long as the jack is plugged in.

**If the device doesn't appear** (`run-loopback.sh enum` reports `no_device_after_rescan`): check the kit's power LED and that it was on before bc2, then power bc2 off and on again with the kit still on.

**Checked by:** Subaya runs of `run-loopback.sh ready`. It is red before the sitting (`memlock_below_64MiB`, run 309, plan 4.C R1a) and should be green after (`memlock_kib=262144 helper=yes`, R1b), followed by `enum` (R3: Gen2 x4, BAR0 assigned, the ID register reads back).

## ss 6: David's window (plan 6.C, one sitting)

**Done 2026-12-27** (David, confirmed at the console): the MOK enrolled, the `slotshield` group
(gid 972) given to the bench user, the link at 5GT/s x4. The bench runs that followed are in
`docs/hw/runs/hw-339-356.md`.

**Why:** the driver (`sw/driver/`) loads on bc2 only if it's signed by a key the kernel trusts, because bc2 runs Secure Boot with kernel lockdown. Design 1765 ("Module signing", David Q2504) decided:
- a SlotShield MOK, enrolled at bc2's console;
- used only by the root helper's `drv-load`, which builds only commits on a branch of our GitHub repository.

This sitting installs that helper, makes the key, enrols it, and gives the bench user the `slotshield` group for `/dev/slotshield0`. Everything after it is a Subaya bench run with nobody present.

**The trust boundary this accepts (David, 2026-12-27, choice 1).** Loading a module signed with this key is root on bc2, and `drv-load` builds any commit reachable from a branch of our repository.
- The bench runner runs as `stonelyd`, and so do the Coxswain members on bc2, and that user can push branches.
- So any bench script, and anyone who can push a branch, can effectively get root on bc2.
- What the helper does stop: forks (a pull request's commits are on no branch of ours) and anyone without push access.
- The tighter mode is one line in the helper: `ACCEPT=main` builds only commits merged into `main` through a PR with green checks. The `main` ruleset requires no approval, so a holder of the owner's token can still merge its own PR: against the bench user, `main` adds a public PR trail and green CI, not a review. It does keep out scratch branches and anyone without merge rights. Switching needs a new helper on `main` and steps 2 and 3 of this sitting again.

**It takes about 15 minutes, and step 6 reboots bc2.** The reboot stops the bench runner and every Coxswain session on bc2. Tell the coxswain before step 6; nothing may be mid-run then. Work at bc2's own screen and keyboard: step 6 needs the console. The kit stays as it is (switched on, build 932 in flash). Don't touch it.

**How to follow it.** Paste each block into a terminal on bc2 as yourself (`stonelyd`). `sudo` asks for your password the first time.
- A command with no expected output listed prints nothing when it works.
- If any command prints an error, or something other than what's listed, stop there and tell the coxswain what it printed. The module is never loaded in this sitting, so stopping part-way leaves bc2 working as before.
- **If you come back to it after a stop:** start again at step 2. In step 3, `useradd: user 'ss-build' already exists` and `groupadd: group 'slotshield' already exists` are fine on a second pass, and the `grep -x` check then prints each of its two lines twice. Every other line must still match.

**1. Packages.** None: bench run 334 found the kernel headers, `make`, gcc 15.2.0, `sign-file`, `openssl` and `mokutil` installed, and plan 6.C's build-only bench run (339) built the module as the bench user, with modpost silent against bc2's own `Module.symvers`. Kbuild's notices there are harmless: "the compiler differs" names the same gcc 15.2.0-16ubuntu1 differently, and without `pahole` the module simply has no BTF, which it doesn't need.

**2. The reviewed files, from `main`, checked:**

```sh
cd /home/stonelyd/.coxswain/repos/Seiraiyu/SlotShield && git fetch -q origin
git show origin/main:sw/bench/root/ss-pcie-helper > /tmp/ss-pcie-helper
git show origin/main:sw/driver/70-slotshield.rules > /tmp/70-slotshield.rules
sha256sum /tmp/ss-pcie-helper /tmp/70-slotshield.rules
```

The first three lines print nothing. `sha256sum` must print exactly these two lines. If either differs, or `git fetch` prints an error, stop and tell the coxswain: you'd be installing a file nobody reviewed.

```text
ded581968d857d0546c77080bd6eafab914d2ccc114fe8bcdb537706248c7b69  /tmp/ss-pcie-helper
e66e940d0c25dca25220dc26bad953673f90b8b3cd0a9ebb809239172662a4b5  /tmp/70-slotshield.rules
```

**3. The helper, its build user and what that user may not do, the group and the udev rule.** The sudoers line from ss 4 stays as it is; it already allows the new verbs.

The helper builds the driver as `ss-build`, a system user with no home and no login that exists only for this. A shared user such as `nobody` won't do: another service running as it could swap the module between the build and root signing it.

```sh
sudo install -o root -g root -m 0755 /tmp/ss-pcie-helper /usr/local/sbin/ss-pcie-helper
sudo useradd --system --no-create-home --shell /usr/sbin/nologin ss-build
sudo install -d -o root -g root -m 0700 /var/lib/slotshield
sudo groupadd --system slotshield
sudo usermod -aG slotshield stonelyd
sudo install -o root -g root -m 0644 /tmp/70-slotshield.rules /etc/udev/rules.d/70-slotshield.rules
sudo udevadm control --reload-rules
echo ss-build | sudo tee -a /etc/cron.deny /etc/at.deny > /dev/null
printf '%s\n' '// SlotShield (plan 6.C): ss-build may not turn on linger, so it never gets a systemd user manager' \
  'polkit.addRule(function (action, subject) {' \
  '  if (subject.user == "ss-build" &&' \
  '      (action.id == "org.freedesktop.login1.set-self-linger" ||' \
  '       action.id == "org.freedesktop.login1.set-user-linger")) {' \
  '    return polkit.Result.NO;' \
  '  }' \
  '});' | sudo tee /etc/polkit-1/rules.d/49-slotshield-ss-build.rules > /dev/null
sudo -n /usr/local/sbin/ss-pcie-helper drv-unload
id -u ss-build
grep -x ss-build /etc/cron.deny /etc/at.deny
sleep 2
sudo runuser -u ss-build -- loginctl enable-linger ss-build
test -e /var/lib/systemd/linger/ss-build && echo Linger=yes || echo Linger=no
```

The first nine commands (from `install` to the `printf … | sudo tee` that writes the polkit rule) print nothing. `sleep 2` gives polkit time to load the new rule. Then the last five commands must print, in order:
1. `not loaded`. If `sudo` asks for a password here instead, the ss 4 sudoers line is missing: stop and tell the coxswain;
2. a number below 1000;
3. two lines, `/etc/cron.deny:ss-build` and `/etc/at.deny:ss-build`;
4. an error from `loginctl`, such as `Could not enable linger: Access denied` (that's the polkit rule refusing it);
5. `Linger=no`.

If the fourth prints no error, or the fifth prints `Linger=yes`, run `sudo loginctl disable-linger ss-build`, stop, and tell the coxswain.

What each one proves:
- `not loaded` proves the new helper runs through sudo without a password;
- the number is `ss-build`'s uid, and below 1000 means a system user;
- the deny lines stop `ss-build` scheduling a `cron` or `at` job, which would outlive the helper killing its processes;
- the polkit rule stops it turning on linger. Without the rule, logind lets any user do that for itself, and lingering gives the user a `systemd --user` manager at every boot, which could start jobs of its own;
- the helper kills every `ss-build` process before each build, after it, and on every way out: a failed build, and a hang-up, interrupt or termination (a timed-out or cancelled bench run). A SIGKILL, which no program can catch, or a second signal during that cleanup can skip it; the kill before the next build covers that. So nothing one build leaves behind reaches the next.

The new group reaches the bench runner at the reboot in step 6.

**4. The signing key.** Root-only, under `/etc/slotshield/mok/`. These are the same certificate settings Ubuntu uses for its own DKMS MOK (module signing only):

```sh
sudo install -d -o root -g root -m 0700 /etc/slotshield /etc/slotshield/mok
printf '%s\n' '[ req ]' 'distinguished_name = dn' 'prompt = no' 'x509_extensions = ext' \
  '[ dn ]' 'CN = SlotShield bench module signing (bc2)' \
  '[ ext ]' 'basicConstraints = critical,CA:FALSE' 'keyUsage = digitalSignature' \
  'extendedKeyUsage = codeSigning,1.3.6.1.4.1.2312.16.1.2' \
  'subjectKeyIdentifier = hash' 'authorityKeyIdentifier = keyid' \
  | sudo tee /etc/slotshield/mok/openssl.cnf > /dev/null
sudo openssl req -new -x509 -newkey rsa:3072 -sha256 -nodes -days 3650 \
  -config /etc/slotshield/mok/openssl.cnf \
  -keyout /etc/slotshield/mok/slotshield-mok.priv \
  -outform DER -out /etc/slotshield/mok/slotshield-mok.der
sudo chmod 0400 /etc/slotshield/mok/slotshield-mok.priv
sudo openssl x509 -inform DER -in /etc/slotshield/mok/slotshield-mok.der -noout -subject -enddate -ext extendedKeyUsage
```

`openssl req` prints a row of dots and `+` signs while it makes the key, then a line of dashes; that's normal. The other lines print nothing, except the last command, which prints three things:
- `subject=CN = SlotShield bench module signing (bc2)` (or the same without spaces around the `=`);
- a `notAfter=` date in 2036;
- `X509v3 Extended Key Usage:` followed, on the next line, by `Code Signing, 1.3.6.1.4.1.2312.16.1.2`.

If any of the three differs, or a line says `error`, stop and tell the coxswain. Nothing is enrolled yet, so the key can be made again.

**5. Ask for enrolment:**

```sh
sudo mokutil --import /etc/slotshield/mok/slotshield-mok.der
```

It asks for a one-time password (`input password:`), then for the same again (`input password again:`). Choose any password; you type it once more at the console in step 6, and then it's spent. Keep it until then. Then:

```sh
sudo mokutil --list-new | grep 'CN=SlotShield'
```

It must print one line holding `CN=SlotShield bench module signing (bc2)` (mokutil shows it as the certificate's `Subject:`). That means the request is queued for the next boot. If it prints nothing, run the `--import` command once more. If it still prints nothing, stop and tell the coxswain.

**6. Reboot and enrol at the console** (the one physical step). Tell the coxswain "rebooting bc2 now", then:

```sh
sudo reboot
```

Before Ubuntu starts, a blue screen titled **Shim UEFI key management** says "Press any key to perform MOK management" for 10 seconds. Press a key. Then choose, in order:
1. **Enroll MOK**
2. **Continue**
3. **Yes** (to "Enroll the key(s)?")
4. Type the one-time password from step 5.
5. **Reboot**

If you miss the 10 seconds, bc2 boots normally without the key. That does no harm. Once it's up, run `sudo mokutil --list-new`:
- if it still shows the SlotShield certificate, the request is still waiting: run `sudo reboot` and catch the blue screen this time;
- if it shows nothing, the request was dropped: repeat step 5 (a new one-time password), then step 6.

If the password is refused at the blue screen, it lets you try again; after too many failures it reboots without the key, and the second case above applies.

The bench runner and the Coxswain worker come back by themselves after the boot. Tell the coxswain "bc2 is back".

**7. Check, and report.** After bc2 is back:

```sh
sudo mokutil --test-key /etc/slotshield/mok/slotshield-mok.der
id stonelyd | tr ',' '\n' | grep slotshield
sudo -n /usr/local/sbin/ss-pcie-helper lnk | grep LnkSta:
```

They must print, in order:
- `/etc/slotshield/mok/slotshield-mok.der is already enrolled`;
- a line holding `(slotshield)`, for example `1001(slotshield)`;
- a line starting `LnkSta:` that holds `Speed 5GT/s` and `Width x4` (the kit came back at Gen2 x4).

What to do if one doesn't:
- **The first says `is not enrolled`:** the enrolment didn't happen. Repeat step 5, then step 6.
- **The second prints nothing:** the group change didn't take. Run `sudo usermod -aG slotshield stonelyd` and `sudo reboot`, then check again.
- **The third shows another speed or width, or nothing:** the key is fine, but the kit's link isn't what it was. Don't touch the kit. Tell the coxswain what it printed; it's checked by a bench run, not by hand.

Paste the three outputs to the coxswain. That is the confirmation the step is ticked on.

**What this doesn't do:** it installs no module. `slotshield.ko` is never put under `/lib/modules` or named in `modules-load.d`, so bc2 always boots without it, and every bench run loads and unloads it. The private key never leaves `/etc/slotshield/mok/` and is readable only by root.

## Not done yet, and cautions

- **Never program `libero-smoke`.** It has no pin assignments, so Libero places its I/O anywhere, and it could drive pins wired to something on the board. Program only pinned images, such as `bringup`.
- **The power monitor.** Read from a Windows laptop running PowerMonitor (decided 2026-12-15).
