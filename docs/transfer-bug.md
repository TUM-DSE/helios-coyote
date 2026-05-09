# Coyote LOCAL_TRANSFER receive-window hang

Date: 2026-05-09

## Symptom

`helios-host` can time out while polling `LOCAL_TRANSFER` completion:

```text
Timed out waiting for LOCAL_TRANSFER completion
```

When this happens, Coyote host DMA stats show H2C activity/completions but no new C2H request/completion, matching the original failure pattern:

```text
request cnt H2C: <increases>
request cnt C2H: <does not increase>
completion cnt H2C: <increases>
completion cnt C2H: <does not increase>
```

After the hang, subsequent smaller transfers may also fail until the FPGA/driver are redeployed/reset.

## Reproduction notes

After a clean deploy of `helios-u280`, this succeeds:

```sh
./helios-host/bin/helios-host \
  --input-hex 01020304 \
  --timeout-ms 3000 \
  --rx-window 64 \
  --verbose
```

Observed output:

```text
TX bytes: 6
TX[0:64]: 01 02 01 02 03 04
RX bytes: 8
RX[0:64]: 02 00 23 00 00 10 00 30
iteration_count=2 cycle_count=35 correction_bytes=5
```

DMA stats after the successful run:

```text
request cnt H2C: 1
request cnt C2H: 1
completion cnt H2C: 1
completion cnt C2H: 1
beat cnt H2C: 1
beat cnt C2H: 1
```

With the same bitstream/driver state, this reproducibly hangs:

```sh
./helios-host/bin/helios-host \
  --input-hex 01020304 \
  --timeout-ms 3000 \
  --rx-window 128 \
  --verbose
```

Observed post-hang stats from one run:

```text
request cnt H2C: 2
request cnt C2H: 1
completion cnt H2C: 2
completion cnt C2H: 1
beat cnt H2C: 2
beat cnt C2H: 1
```

## What this indicates

The issue is tied to the requested receive window length, not to the Helios protocol bytes themselves.

The current Helios/Coyote wrapper produces one 512-bit Coyote host-stream beat for the tested response. A 64-byte receive window completes because it matches one stream beat. A larger receive window, such as 128 bytes or the historical default 4096 bytes, asks Coyote's `LOCAL_TRANSFER` to receive more stream data than the FPGA user logic produces.

`tlast`/`tkeep` on the FPGA output stream did not make the host-side `LOCAL_TRANSFER` complete early in this setup. The transfer completion behaved as fixed-length with respect to the destination `localSg.len`.

## Useful reset/deploy command used during debugging

```sh
cd /scratch/theo/helios-coyote
export FDEV_NAME=u280
export FPGA_BDF=0000:c1:00.0
export FPGA_PART_HINT=xcu280
export FPGA_BITSTREAM=/scratch/theo/helios-coyote/helios-u280/bitstreams/cyt_top.bit
export FPGA_LTX=/scratch/theo/helios-coyote/helios-u280/bitstreams/cyt_top.ltx

nix develop .#ultrascale --command bash -lc \
  'deploy-hw --timeout 180 --program-timeout 600 /scratch/theo/helios-coyote/helios-u280/bitstreams/cyt_top.bit'
```

## xdb notes from this debug session

These were tooling observations, not root causes of the transfer hang:

- `xdb capture` and `xdb ilas` did not apply `FPGA_LTX` / `PROBES.FILE` before `refresh_hw_device`, so probes were empty or capture failed on an already-programmed board.
- `xdb ilas` assumed every `hw_probe` has `PORT_WIDTH`; constants/optimized probes in this design did not.
- `xdb sim run 500 ns` wedged the simulation session at time 0 for this Coyote testbench; subsequent `xdb sim time` calls timed out.
