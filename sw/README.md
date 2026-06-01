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

## Protocol notes

- Command bytes:
  - `0x01` = START_DECODING_MSG
  - `0x02` = MEASUREMENT_DATA_HEADER
- Response decoding assumes:
  - byte 0: iteration count
  - byte 1: cycle count high
  - byte 2: cycle count low
  - remaining bytes: correction payload
- The expected correction payload size is selected by `--distance` and `--noise-model`; this must match the programmed bitstream.

See `.plans/protocol-host-helios.md` for AXIS lane-order and framing details.

## Phase-1 limitation

Current receive framing depends on hardware-side partial-word idle flush behavior. The transport uses timeout-based collection and returns received bytes for protocol decoding.
