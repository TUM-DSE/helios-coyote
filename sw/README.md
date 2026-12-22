# Helios Host Runner

This directory contains host-side software for driving the Helios hardware path through Coyote host streams.

## Targets

- `helios-host`: end-to-end runner (encode -> transport -> decode)
- `helios-protocol-test`: protocol codec test (from `sw/tests/`)

## Build

From repo root:

```bash
cd sw
cmake --preset sw-default
cmake --build .build -j
```

## Usage

Show options:

```bash
./.build/helios-host --help
```

Run with inline hex measurements:

```bash
./.build/helios-host \
  --input-hex "aa55ff00" \
  --distance 7 \
  --noise-model phenom \
  --timeout-ms 1000 \
  --rx-window 4096 \
  --verbose
```

Use `--noise-model circuit` when running against a `helios-d<d>-circuit-*` bitstream so the receive window is sized for the larger circuit-level correction payload.

Run with binary input file:

```bash
./.build/helios-host --input-file measurements.bin --output-file rx.bin
```

For a QShell-integrated phenomenological application, wrap the native Helios
request in the current 48-byte QSH2 record header and select the programmed
code distance:

```bash
nix run .#helios-host -- --qshell \
  --distance 3 --noise-model phenom \
  --context 4660 --round 1 --route 1 \
  --source-endpoint 10 --decoder-endpoint 20 --route-version 1 \
  --input-hex 01020304 --verbose
```

The response must preserve context, round, capability, and route generation;
swap source and destination; select the sparse-correction schema; and report ABI
2. The hardware adapter supports multi-beat requests and responses for the
QShell-integrated d3, d9, and d13 packages. Its declared payload length preserves
valid zero-valued final correction bytes even though the DMA receive window is
zero-filled.

## Protocol notes

- Command bytes:
  - `0x01` = START_DECODING_MSG
  - `0x02` = MEASUREMENT_DATA_HEADER
- With `--qshell`, bytes 0--47 carry the QSH2 header and the native Helios
  protocol starts at byte 48. Payload bytes continue on later AXI-stream beats
  when the native request exceeds the first beat's 16-byte payload area.
- Native response decoding assumes:
  - byte 0: iteration count
  - byte 1: cycle count high
  - byte 2: cycle count low
  - remaining bytes: correction payload
- The expected correction payload size is selected by `--distance` and `--noise-model`; this must match the programmed bitstream. Circuit-noise correction layout uses the exact diagonal-hook geometry `(X-2)*(Z-1)`, changing response sizes at distances 7 and above (distances 3 and 5 remain unchanged). Native responses have no negotiated length/version field: the host posts a receive descriptor before decoding, so mismatched old host/new image pairs are not guaranteed to fail safely and may complete short or hang. Rebuild and deploy the matching host and bitstream together; old and corrected native artifacts are not interchangeable. The host's post-completion exact-length check detects completed truncated/oversized responses but cannot prevent a DMA mismatch. QSH2 carries a declared payload length and rejects invalid lengths after completion; its 1024-byte total record limit leaves 976 payload bytes, which does not cover d15 circuit's 1143-byte native payload (including its 3-byte header), so d15 circuit is not supported through this QSH2 record profile. The unsupported d15 circuit QSH2 hardware targets are not exported; standalone/native d15 targets remain available.

See `.plans/protocol-host-helios.md` for AXIS lane-order and framing details.

## Phase-1 limitation

Current receive framing depends on hardware-side partial-word idle flush behavior. The transport uses timeout-based collection and returns received bytes for protocol decoding.
