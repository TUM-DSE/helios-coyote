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

## Development shells

```bash
nix develop               # default shell
nix develop .#ultrascale  # U280 Xilinx tools
nix develop .#versal      # V80 Xilinx tools
```

`check-xilinx-env` is available inside `nix develop`. `devShells.xilinx` is an alias of `devShells.ultrascale`.

## Building

```bash
nix flake check                                  # tests and simulations, no board
nix build .#helios-host                          # host runner
nix build .#helios-d9-circuit-qshell-v80-app     # Helios d9 as a QShell V80 application
nix build .#helios-d9-circuit-v80                # standalone Helios d9 image (no QShell)
```

The QShell application builds against the QShell V80 shell of the pinned QShell revision and builds that shell too if it is not cached. Its timing summary is in `result/reports/config_0/shell_timing_summary_c0.rpt` and the outcome in `result/metadata/validation.json`. Timing misses are warnings: the build still produces the image and records the miss; routing and DRC errors fail the build.

Other distances, noise models, the U280 integrated image, the mixed multi-slot configurations and the intermediate stages are described in [docs/builds.md](docs/builds.md).

## Examples and hardware tests

Examples are tested configurations. Each builds all its images and fails if an image misses timing on the 333 MHz static clock; `result/timing.json` holds the timing of every image.

| Example | Contents |
| --- | --- |
| `helios-d9` | Single-slot QShell V80 shell with Helios d9 |
| `v80-multislot` | Three-slot QShell V80 shell (d3, d9, loopback) and its application sets |
| `v80-multislot-a72` | The same three slots on a static with the V80's A72, and the A72 boot image |
| `v80-aurora-peer-helios-d9` | Helios d9 behind the QShell peer link, and the partner image |

```bash
nix build .#examples.helios-d9
```

Hardware tests run these images on a board and compare the results with RTL simulation:

```bash
nix run .#hardwareTests.v80-multislot -- --board v80
nix run .#hardwareTests.v80-multislot-a72 -- --board v80 --driver <coyote_driver.ko>
nix run .#hardwareTests.v80-peer -- --board v80 --partner-host <host>
```

`v80-multislot-a72` boots Linux on the A72 and checks the A72's reads of the shell registers and QShell's control identity (expected from the shell's configuration), decodes on all three slots, and reloads slot 0 under traffic while the A72 polls the other slots' TLB windows and a shell register.

See QShell's [hardware test documentation](https://github.com/TUM-DSE/QShell/blob/develop/docs/hardware-tests.md) for the options and results.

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
- `coyote-driver-ultrascale_plus-<host>` (e.g. `nix build .#coyote-driver-ultrascale_plus-rose`)
- `coyote-driver-versal-<host>` (e.g. `nix build .#coyote-driver-versal-rose`)
- `program-cli`
- `unload-driver` (unloads the Coyote kernel driver if present)
- `hot-reset`
- `insert-driver`

Hardware packages are listed in [docs/builds.md](docs/builds.md); `nix flake show` lists every output.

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

