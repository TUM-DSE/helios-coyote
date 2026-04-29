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

## Quick Start

```bash
# enter default dev shell
nix develop

# or enter Xilinx-oriented shell
nix develop .#xilinx

# inspect exported commands
nix flake show

# common commands
check-xilinx-env
nix build .#helios-host
build-hw
```

Or directly:

```bash
nix build .#helios-host
nix run .#build-hw
```

`check-xilinx-env` is available inside `nix develop`.

`compile_commands.json` is maintained from `${QCOS_BUILD_ROOT:-.build}/sw/compile_commands.json`.

You can relocate all build outputs (sw/hw/driver) by setting `QCOS_BUILD_ROOT`, e.g. `export QCOS_BUILD_ROOT=/scratch/theo/helios-coyote-build`.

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

- `check-xilinx-env` (dev shell tool)
- `build-hw`
- `helios-host` (build with `nix build .#helios-host`)
- `build-driver`
- `program-cli`
- `hot-reset`
- `insert-driver`
- `reload-driver`

Use `nix flake show` for the exact package/app outputs.

## aarch64 Note

Coyote software defaults to AVX-oriented flags. The `helios-host` package build sets `-DEN_AVX=0` automatically on non-`x86_64` systems.

