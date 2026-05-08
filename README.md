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
nix develop .#ultrascale  # default u280-oriented env
nix develop .#versal      # default v80-oriented env

# inspect exported commands
nix flake show

# common commands
check-xilinx-env
nix build .#helios-host
nix build .#helios-versal
nix build .#helios-ultrascale-static
nix build .#helios-ultrascale
nix build .#helios-versal-sim
nix build .#helios-u280-sim
nix run .#vivado -- -version
```

Or directly:

```bash
nix build .#helios-host
nix build .#helios-versal
nix build .#helios-ultrascale-static
nix build .#helios-ultrascale
nix build .#helios-versal-sim
nix build .#helios-u280-sim
nix run .#vivado -- -version
```

`check-xilinx-env` is available inside `nix develop`.

`devShells.xilinx` remains as a backward-compatible alias to `devShells.ultrascale`.

`helios-u280-static` and `helios-u280-app` remain as backward-compatible package aliases to `helios-ultrascale-static` and `helios-ultrascale`.

Both hardware flows are staged internally so long synthesis, routing, and bitgen steps can be reused without exposing intermediate packages in the public flake interface.

`compile_commands.json` is maintained from `${QCOS_BUILD_ROOT:-.build}/sw/compile_commands.json`.

`QCOS_BUILD_ROOT` controls mutable local outputs such as the auto-configured `sw` build tree and tool logs, e.g. `export QCOS_BUILD_ROOT=/scratch/theo/helios-coyote-build`.

`verible.filelist` is auto-maintained from tracked HDL sources via `scripts/gen-verible-filelist.sh` (disable with `QCOS_SKIP_AUTO_VERIBLE_FILELIST=1`).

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
- `hw_server` (`nix run .#hw_server -- ...`)
- `vitis_hls` (`nix run .#vitis_hls -- ...`)
- `check-xilinx-env` (dev shell tool)
- `deploy-hw`
- `helios-host` (build with `nix build .#helios-host`)
- `helios-versal` (build with `nix build .#helios-versal`)
- `helios-ultrascale-static` (build with `nix build .#helios-ultrascale-static`)
- `helios-ultrascale` (build with `nix build .#helios-ultrascale`)
- `helios-versal-sim` (build with `nix build .#helios-versal-sim`)
- `helios-u280-sim` (build with `nix build .#helios-u280-sim`)
- `coyote-driver-ultrascale_plus-<host>` (e.g. `nix build .#coyote-driver-ultrascale_plus-rose`)
- `coyote-driver-versal-<host>` (e.g. `nix build .#coyote-driver-versal-rose`)
- `program-cli`
- `hot-reset`
- `insert-driver`
- `reload-driver`

Use `nix flake show` for the exact package/app outputs.

## Simulation Workflow

Platform dev shells now export `xdb sim` defaults for the packaged Vivado simulation project:

- `XDB_SIM_PACKAGE_PROJECT`
- `XDB_SIM_WORKSPACE`
- `XDB_SIM_PROJECT`
- `XDB_SIM_SIMSET`
- `XDB_SIM_TOP`
- `XDB_SIM_MODE`
- `XDB_SIM_SESSION`

Typical flow:

```bash
nix build .#helios-versal-sim
nix develop .#versal
xdb sim launch
```

Or on UltraScale:

```bash
nix build .#helios-u280-sim
nix develop .#ultrascale
xdb sim launch
```

The packaged simulation project is exposed under `$out/project/sim/helios-coyote.xpr`. `xdb` is expected to materialize that read-only package into `XDB_SIM_WORKSPACE` before opening the writable `XDB_SIM_PROJECT` path.

## Platform-Aware Build/Deploy Behavior

`program-cli` and `deploy-hw` default to packaged hardware outputs when no explicit image path is provided:

- `u280`/UltraScale+: `nix build .#helios-ultrascale`
- `v80`/Versal: `nix build .#helios-versal`

You can still override the image explicitly with a positional argument or `FPGA_BITSTREAM=/path/to/image.{bit,pdi}`.

`insert-driver`, `reload-driver`, and `deploy-hw` default to the host-specific driver package for the resolved target platform, i.e. `coyote-driver-<target-platform>-<hostname>`.

## Required Environment Variables

To avoid host-specific hardcoded defaults, deployment/programming requires explicit environment configuration:

- `FPGA_BDF`: PCIe BDF of the card (used by `hot-reset` / `deploy-hw`)
- `FPGA_PART_HINT`: substring used by `program-cli` to select the target FPGA part in Vivado

Optional shared path variables:

- `FPGA_PACKAGE`: overrides which flake package `program-cli` and `deploy-hw` use by default
- `COYOTE_DRIVER_PACKAGE`: overrides which flake package provides the default driver module for `insert-driver`, `reload-driver`, and `deploy-hw` (by default this resolves to `coyote-driver-<target-platform>-<hostname>`)
- `FPGA_BITSTREAM`: overrides default image path for `program-cli` and `deploy-hw` (`.bit` on UltraScale+, `.pdi` on Versal)
- `FPGA_LTX`: probe file path (used by `xdb program`)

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

