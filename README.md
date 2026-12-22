# Helios-in-Coyote

This repository packages **Helios** into the **Coyote** workflow, including host-side build/program/driver support.

## Scope

This repo is responsible for:

- integrating Helios-oriented hardware/software flow into Coyote,
- providing reproducible developer workflows via Nix flakes,
- supporting host-side operations (build, programming, driver lifecycle, run/debug).

## Current Base

The project is currently bootstrapped from Coyote `examples/01_hello_world` and adapted out-of-tree.

## Prerequisites

- Nix with flakes enabled
- Linux host
- Access to cluster Xilinx environment (`xilinx-shell`) for hardware flows
- Vendor tools and licenses available under `/share/xilinx`

## Quick Start

```bash
# enter default dev shell
nix develop

# or enter platform-specific Xilinx shells
nix develop .#ultrascale  # u280-oriented env
nix develop .#versal      # v80-oriented env

# inspect exported commands
nix flake show

# common commands
check-xilinx-env
nix build .#helios-host
nix build .#helios-v80
nix build .#helios-u280-static
nix build .#helios-u280
nix build .#helios-v80-sim
nix build .#helios-u280-sim
nix run .#vivado -- -version
```

## QShell Migration

The `qshell-migration` branch preserves every standalone Helios package. U280
uses the accepted aggregate QShell flow, while V80 retains its separate
application package:

```bash
# U280: imported static + QShell/Aurora + Helios, implemented together.
nix build -L .#helios-d3-phenom-qshell-u280-integrated \
  -o result-helios-u280-integrated --keep-failed

# V80: build QShell once, then route Helios as an application.
# Run the first command in the QShell repository.
nix build -L .#qshell-v80-shell -o result-v80-shell
nix build -L .#helios-d3-phenom-qshell-v80-app -o result-helios-v80-app

# Short aliases:
nix build -L .#helios-qshell-u280-integrated
nix build -L .#helios-qshell-v80-app
```

The U280 target pins QShell `u280-narrow-retry`
`c4179da5303db1007a6c5ecdc69b8e51c70b1f14`, Coyote
`6b9b0ae2b2928d9d0c9afce4313fcec3f128b705`, and coyote-nix
`e5903283e89e0bff63be0cbc42788e94c8a7b758`. It imports Coyote's routed static
checkpoint, synthesizes QShell/Aurora and Helios config 0, links all three
layers before one implementation pass, and packages the aggregate routed
checkpoint with final PR disabled. The result is a deployable full `.bit`/`.ltx`
image, not a separately routed application partial.

V80 remains a `BUILD_APP=1` package against the exact QShell shell from the same
QShell revision. Helios has no co-processor dependency.

The application supports the d3 phenomenological decoder in one QSH2
request/response beat. Its adapter validates and removes the 48-byte ABI-2
header before the unchanged Helios wrapper, then emits a correction record with
the exact response length, correction schema, swapped endpoints, and preserved
route identity. The circuit-noise path also has a multi-beat record adapter
for larger distances.

### Mixed-size V80 configuration

`helios-mixed-qshell-v80-app` supplies one complete application configuration
against the exact `qshell-v80-regions-shell` parent:

| Physical region | Application |
| --- | --- |
| 0 | Helios d=3, circuit noise |
| 1 | QShell loopback |
| 2 | Helios d=13, circuit noise |

Each region has a separate source directory and synthesis project, including
its own distance-specific configuration header. Physical envelopes are declared
by QShell through the generic Coyote region-layout API, not inferred from code
distance or duplicated here. This configuration does not relocate partials or
permit mixing images from unrelated parent shells.

```bash
# Source-only assembly; no FPGA tools or hardware access.
nix build -L .#helios-mixed-qshell-hw-source
# Strict implementation of every region against the locked parent shell.
nix build -L .#helios-mixed-qshell-v80-app
```

Source assembly alone does not qualify fit, DFX compatibility, timing or runtime
correctness. Hardware validation must retain exact image/source identities,
compare each decoder's corrections with RTL simulation, and measure concurrent
in-flight work at the common-clock slot boundaries. Such boundary traces do not
directly observe internal decoder stages. The loopback is not a decoder.

`helios-mixed-decoders-qshell-v80-app` instead installs Helios d=9 in region 1
for the rebuttal workloads; its source-only target is
`helios-mixed-decoders-qshell-hw-source`. Both variants retain d=3 in region 0
and d=13 in region 2. Implement and qualify each complete configuration; this
is not an independently validated target-only replacement workflow.

Both mixed configurations use QShell's explicit packed-return parent and require
`qshell mixed-replay --packed-return`. The matching strict single-region app
outputs are `helios-d3-circuit-qshell-v80-packed-app`,
`helios-d9-circuit-qshell-v80-packed-app`, and
`helios-d13-circuit-qshell-v80-packed-app`, all against
`qshell-v80-packed-shell`. Legacy app outputs retain their legacy parent.
These are build configurations, not claims of routed or hardware qualification.

The d3 native-wide QShell application oracle is an exhaustive, device-free
check against the actual 4×1×3 circuit RTL wrapper. Each five-byte native
request is `01 02 s0 s1 s2`, where the low nibbles of `s0..s2` carry syndrome
bits `[3:0]`, `[7:4]`, `[11:8]` for separate rounds and each high nibble is
zero. It compares all 4096 12-bit patterns with the actual byte-serial
application, exercises response backpressure and reset recovery, and retains
exact framed request/response fixtures plus source/tool/config hashes in the
check output:

```bash
nix build -L .#checks.x86_64-linux.qshell-native-application
```

The native-wide response fixture is the replay reference for later hardware
comparison; the byte-serial run is an independent correction/counter
cross-check. Native and serial d3 cycle and iteration bytes are compared
explicitly, not assumed equivalent. The application preserves QSH2 context and
route identities, swaps correction endpoints, and emits response
`record_sequence=0` per its existing adapter contract.

The host runner can generate and decode this record format:

```bash
nix run .#helios-host -- --qshell \
  --distance 3 --noise-model phenom \
  --context 4660 --round 1 --route 1 \
  --source-endpoint 10 --decoder-endpoint 20 --route-version 1 \
  --input-hex 01020304 --verbose
```

Do not treat the U280 integrated image as a runtime application replacement.
The V80 application still requires its compatible QShell shell to be resident.

Or directly:

```bash
nix build .#helios-host
nix build .#helios-v80
nix build .#helios-u280-static
nix build .#helios-u280
nix build .#helios-v80-sim
nix build .#helios-u280-sim
nix run .#vivado -- -version
```

`check-xilinx-env` is available inside `nix develop`.

`devShells.xilinx` remains as a backward-compatible alias to `devShells.ultrascale`.

Hardware and simulation package names use board-oriented naming (`u280`, `v80`). Only driver packages use platform-oriented naming (`ultrascale_plus`, `versal`).

Hardware packages are emitted per code distance and noise model. The explicit names are `helios-d<d>-phenom-v80`, `helios-d<d>-phenom-v80-sim`, `helios-d<d>-phenom-u280`, `helios-d<d>-phenom-u280-static`, `helios-d<d>-phenom-u280-sim`, plus matching `helios-d<d>-circuit-*` packages. The configured distances are 3, 5, 7, 9, 11, 13, 15, 17, 19, and 21. Existing `helios-d<d>-v80`, `helios-d<d>-u280`, and related simulation/static names remain phenom aliases. The legacy `helios-v80`, `helios-u280`, and related simulation/static names remain aliases for distance-3 phenom builds.

Both hardware flows are staged internally so long synthesis, routing, and bitgen steps can be reused without exposing intermediate packages in the public flake interface.

`compile_commands.json` is maintained automatically for editor tooling by the Helios dev shell. By default, the CMake build tree lives outside the repository under `${XDG_CACHE_HOME:-$HOME/.cache}/helios-coyote/...`, and the repository root contains only a `compile_commands.json` symlink.

`HELIOS_COMPILE_COMMANDS_ROOT` overrides that external build root if needed, e.g. `export HELIOS_COMPILE_COMMANDS_ROOT=/scratch/theo/helios-coyote-compile-db`. Set `HELIOS_SKIP_AUTO_COMPILE_COMMANDS=1` to disable this behavior.

`verible.filelist` is auto-maintained from tracked HDL sources via `scripts/gen-verible-filelist.sh` (disable with `COYOTE_NIX_SKIP_AUTO_VERIBLE_FILELIST=1`).

## Repository Layout

```text
.
├─ flake.nix            # dev shell + workflow commands
├─ flake.lock
├─ .envrc               # direnv entrypoint
├─ hw/                  # hardware flow (Coyote-based)
├─ sw/                  # software/runtime flow
└─ nix/
   └─ tools/            # shell/tool scripts referenced by flake
```

## Flake Workflow Commands

Exposed command-style tools include:

- `xdb` (from the standalone `fpgas/xdb` toolkit, available in `nix develop`)

- `vivado` (`nix run .#vivado -- ...`)
- `hw_server` (`nix run .#hw_server -- ...`; defaults to port 3121 for U280 and 3122 for V80/Versal, and logs to `$HW_SERVER_LOG`, `$XDG_RUNTIME_DIR/hw_server-<port>.log`, or `/tmp/hw_server-$UID-<port>.log`; created logs are made world-writable)
- `vitis_hls` (`nix run .#vitis_hls -- ...`)
- `check-xilinx-env` (dev shell tool)
- `deploy-hw`
- `helios-host` (build with `nix build .#helios-host`; pass `--distance <d>` for larger designs)
- `helios-d<d>-phenom-v80` / `helios-d<d>-phenom-v80-sim` and `helios-d<d>-circuit-v80` / `helios-d<d>-circuit-v80-sim` (e.g. `nix build .#helios-d7-circuit-v80`)
- `helios-d3-phenom-qshell-u280-integrated` (`helios-qshell-u280-integrated` alias) for the imported-static aggregate QShell/Aurora/Helios full image
- `helios-d3-phenom-qshell-v80-app` (`helios-qshell-v80-app` alias) for the QSH2 V80 application-only build; `*-app-synth` and `*-app-routed` expose durable intermediate roots
- `helios-d<d>-phenom-u280-static` / `helios-d<d>-phenom-u280` / `helios-d<d>-phenom-u280-sim` and matching `helios-d<d>-circuit-u280*` packages
- `helios-d<d>-v80`, `helios-d<d>-u280`, and related simulation/static names as phenom aliases
- `helios-v80`, `helios-u280-static`, `helios-u280`, `helios-v80-sim`, `helios-u280-sim` as distance-3 aliases
- `coyote-driver-ultrascale_plus-<host>` (e.g. `nix build .#coyote-driver-ultrascale_plus-rose`)
- `coyote-driver-versal-<host>` (e.g. `nix build .#coyote-driver-versal-rose`)
- `program-cli`
- `unload-driver` (unloads the Coyote kernel driver if present)
- `hot-reset`
- `insert-driver`

Use `nix flake show` for the exact package/app outputs.

### Explicit physical export verification

Default flake checks must not build a complete FPGA merely to inspect exported clock values.
The d9 V80 profile's 250 MHz export contract is checked explicitly with:

```sh
nix build .#helios-d9-v80-export-clock-check
```

This opt-in package depends on the full parent shell and may build it. It verifies exported
clock settings, not actual routed timing closure. The former default
`d9-v80-recurrence-group-locality-profile` check is replaced by this explicit output;
incidental directive, package-name and derivation-layout assertions are not retained.

## Simulation Workflow

Platform dev shells provide the shared `xdb sim` defaults (`XDB_SIM_WORKSPACE`, `XDB_SIM_PROJECT`, `XDB_SIM_SIMSET`, `XDB_SIM_TOP`, `XDB_SIM_MODE`, and `XDB_SIM_SESSION`). The specific simulation package is selected when launching:

```bash
nix build .#helios-d7-circuit-v80-sim
nix develop .#versal
xdb sim launch ./result
```

For U280:

```bash
nix build .#helios-d7-phenom-u280-sim
nix develop .#ultrascale
xdb sim launch ./result
```

After launch, manage the persistent session normally from the same platform shell:

```bash
xdb sim status
xdb sim run 1us
xdb sim close
```

The packaged simulation runtime is exposed under `$out/project/sim`; `xdb sim launch` accepts either the package output root (`$out`/`./result`) or the runtime directory directly. `xdb` materializes that read-only package into `XDB_SIM_WORKSPACE` before opening the writable `XDB_SIM_PROJECT` path.

## Platform-Aware Build/Deploy Behavior

`program-cli` and `deploy-hw` require an explicit FPGA image path or `FPGA_BITSTREAM`. The dev shells intentionally do not set a default hardware package/image because multiple Helios hardware variants can exist for the same platform and distance.

Build the desired image package first, then pass its bitstream/PDI explicitly:

```bash
nix build .#helios-d7-v80
program-cli ./result/cyt_top.pdi
# or
FPGA_BITSTREAM=$PWD/result/cyt_top.pdi deploy-hw
```

Use `.bit` images on UltraScale+/U280 and `.pdi` images on Versal/V80.

`insert-driver` and `deploy-hw` default to the host-specific driver package for the resolved target platform, i.e. `coyote-driver-<target-platform>-<hostname>`. Deployment tooling and driver source are pinned independently from standalone hardware-build inputs so kernel compatibility fixes do not perturb established FPGA build graphs. Driver packages use the host kernel and compiler set exported by the pinned `doctor-cluster-config`.

`hw_server` and `program-cli` use separate default ports per platform so U280 and V80/Versal sessions do not have to kill each other's server: U280 uses `3121`, V80/Versal uses `3122`. Override with `COYOTE_NIX_HW_SERVER_PORT` or `HW_SERVER_PORT` if needed. `program-cli` only restarts same-port `hw_server` processes owned by the current user. Log files created by these wrappers are made world-writable to avoid cross-user failures from stale shared logs.

For multiple cards of the same platform, choose a distinct `COYOTE_NIX_HW_SERVER_PORT`/`HW_SERVER_LOG` per card or session. On Doctor hosts these per-card settings, plus the Vivado JTAG target selector (`FPGA_JTAG_TARGET`), should come from `doctor-cluster-xilinx` site facts. If needed, set `FPGA_JTAG_TARGET` manually to a substring of the Vivado hardware target name, such as the cable serial, so `program-cli` can pick the intended card.

After a secondary-bus reset, `hot-reset` removes the endpoint from the Linux PCI tree and rescans it by default. This avoids stale BAR/register state after FPGA reprogramming that can make the Coyote driver fail to detect XDMA engines. Set `COYOTE_NIX_HOT_RESET_PCI_RESCAN=0` to keep the old pure hot-reset behavior.

### Manual Deploy Sequence

`deploy-hw` is just the standard programming sequence bundled into one command. If it fails in a way that requires manual recovery, run the same steps from the appropriate platform dev shell (`nix develop .#ultrascale` or `nix develop .#versal`):

```bash
unload-driver
hot-reset
program-cli image.bit|image.pdi
hot-reset
set-hugepages
insert-driver [driver.ko] image.bit|image.pdi
```

The image path is required for programming/deploying, either as a positional argument or via `FPGA_BITSTREAM`. The driver argument remains optional when the host-specific driver package can be resolved.

## Required Environment Variables

To avoid host-specific hardcoded defaults, deployment/programming requires explicit environment configuration:

- `FPGA_BDF`: PCIe BDF of the card (used by `hot-reset` / `deploy-hw`)
- `FPGA_PART_HINT`: substring used by `program-cli` to select the target FPGA part in Vivado

Optional shared path variables:

- `COYOTE_DRIVER_PACKAGE`: overrides which flake package provides the default driver module for `insert-driver` and `deploy-hw` (by default this resolves to `coyote-driver-<target-platform>-<hostname>`)
- `FPGA_BITSTREAM`: explicit image path for `program-cli` and `deploy-hw` (`.bit` on UltraScale+, `.pdi` on Versal)
- `FPGA_LTX`: probe file path (used by `xdb program`)
- `COYOTE_NIX_HW_SERVER_PORT` / `HW_SERVER_PORT`: overrides the platform-specific `hw_server` port
- `FPGA_JTAG_TARGET`: optional Vivado hardware target substring used by `program-cli` to disambiguate identical FPGA parts

Example:

```bash
export FDEV_NAME=u280
export FPGA_BDF=0000:c1:00.0
export FPGA_PART_HINT=xcu280
```

For an alternative platform (example):

```bash
export FDEV_NAME=v80
export FPGA_BDF=0000:xx:yy.z
export FPGA_PART_HINT=<your-v80-part-hint>
```

## aarch64 Note

Coyote software defaults to AVX-oriented flags. The `helios-host` package build sets `-DEN_AVX=0` automatically on non-`x86_64` systems.

