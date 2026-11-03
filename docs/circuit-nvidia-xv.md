# Circuit Helios NVIDIA-XV adaptation

This opt-in configuration matches the X marginal of the supplied d15 NVIDIA
X/XV memory circuit. It is **not the untouched published Helios graph**, an
exact weighted DEM decoder, or a two-basis experiment. The original circuit
source and exports are unchanged.

## Evidence and limits

`scripts/prove_nvidia_mapping.py` validates every one of the 3360 original
DETECTOR measurement-record parities against NVIDIA `b116beb98e3b0980540cb0e8062ddcb4cab1aa1e`.
The cached source must have SHA256
`fc04d7ee895470216e2796887e13dc1f81efdd6686ff43349357135d1e411b66`.
The source supplies ancilla plaquette/support identity; no detector-coordinate
sorting or invented circuit coordinates are used.

For source plaquette `(sx,sy)`, define `i=(30-sy)/2` and
`j=(sx-2-2*(i mod 2))/4`; time is unchanged. This 180-degree source-plaquette
reflection bijects all 1680 relevant X detector parities onto `(i,j,k)` in the
16x7x15 PU graph. The initial112 X detectors are ancilla measurements;
subsequent X detectors pair current/previous ancilla measurements. The1568 Z
transitions are omitted, explicitly. The112 terminal X checks pair the final
perfect ancilla with its data support; they are isolated and the stored DEM
has no incident error. Nonzero terminal inputs are rejected, not dropped.

The observable is exactly the final X measurement parity of data qubits0..14.
A spatial boundary at `EW(i,0)` for odd i has mask1; every other channel has
mask0. The proof compares **endpoint AND observable-mask** identities for
all8835 distinct marginal edges, including singleton boundaries, temporal
closure and diagonals, with zero missing/extra edges. Separator components
and whole correlated-error X projections have the same edge set. This says
nothing about independent probabilities or preservation of X/Z correlations.

The published graph does not match this schedule: best reflection/time choice
still misses1372 pairs and adds1176 hook pairs plus96 temporal singletons.
This variant changes hooks from `(i,j-1,k)->(i,j,k+1)` to
`(i,j,k)->(i+2,j,k+1)` and removes the invalid all-PU past temporal boundary.
It keeps Helios's PU, link, root selection, growth, merge, peel and controller
algorithms, including uniform weight2. Inactive channel directions are tied
to the same zero graph signals rather than creating fake stateful links.

Historical fixture provenance is separate from this proof: the original
producer is unproven; reconstruction using NVIDIA b116 is **ASSUMED**. Nominal
p comes from the filename; NVIDIA `from_single_p` is not SI1000. Reuse only the
existing raw traces/residuals/cached Ising outputs. No inference is performed.

## Native directed qualification

The immutable `7fcf055a78dc6f0a8e612a6e2053f5ed3b78ac41` runtime was
compiled/elaborated with Xilinx2025.1 (`xelab --mt 8`) and exercised in one
fresh persistent XDB session. Five directed cases passed exact prediction,
complete correction-boundary equality, native32bit/wire16bit equality and
per-request service-counter checks:

| Stored-DEM case | Prediction | Kernel cycles | Core-byte service cycles | AXIS service cycles |
|---|---:|---:|---:|---:|
| empty |0|15|1438|1530|
|1870, mask0 boundary |0|36|1459|1551|
|7, mask1 boundary |1|36|1459|1551|
|117, diagonalEW pair |0|24|1447|1539|
|11, schedule-specific hook pair |0|24|1447|1539|

The realized package declares `CLK_PERIOD=4ns` and `SIM_CLOCK_PERIOD=4ns`.
These are simulated-cycle observations, not physical-frequency qualification.
All observed low16 overflow flags were0; the independent64bit core service
interval was below2^32, excluding an internal32bit counter wrap in these cases.
The owned session closed normally without force. A previous30s wall-limited
attempt ended before even the empty-case service interval had elapsed; the
successful retry used120s completion wall budget without any RTL change.
A subsequent fresh53-case session used pinned qerror
`d28caaa1b3fb90b39b7c67c432b16566cf5135e6` with opt-in public10us
simulation steps followed by completion queries, avoiding the legacy10ns
poll-loop overhead. All53 raw requests/responses passed independent replay
through `scripts/audit_circuit_evidence.py`:26 fixture categories,6 mask1
cases, all six correction-channel families, and corrections in rounds0,1,13,14
(including final temporal closure). Kernel counts were15 for5 cases,24 for36,
and36 for12; all native32bit/wire16bit counts matched with zero low16
overflows. The five overlapping cases had **identical kernel, core-byte and
AXIS event counters** to the earlier fine-polling run. Normal owned close was
confirmed. Coarse-step idle overshoot is not a decoder latency measurement.

Full53 evidence SHA256:
`585fcc34b47725370484b75d15c9b2126ad2199c161b2f25e62f12e3f9605e6f`.
Raw replay audit SHA256:
`5aea9ba41d0b673124e46aa45c1745ca42ac4676cd810152c8c09692e668c06c`.
These are directed stored-DEM mechanism checks, not a corpus LER estimate.
Full-corpus replay and USER synthesis evidence remain separate pending gates.

## Public host API

The flake exports `circuit-codec`, containing `lib/helios_circuit.py`, a
standalone Python module with no third-party runtime dependencies, and
`share/helios/circuit-contract.json` with source/graph/codec/mapping hashes and
the qualified directed gate. Consumers must pin the Helios revision together
with their matching compiled runtime.

```python
from helios_circuit import CircuitCodec, Geometry, ORIGINAL_ABI, unpack_response
codec = CircuitCodec.from_file("detector-map.json")
codec.validate_circuit_text(circuit_text)  # exact textual SHA256 binding
packet = codec.encode(full_3360_binary_detector_vector)
response = transport.exchange(packet, codec.geometry.response_bytes)
result = codec.validate_response(response, full_3360_binary_detector_vector)
residual_prediction = result["prediction"]
# qerror owns final_prediction = residual_prediction XOR cached_predecoder_obs
```

`validate_response` rejects any correction whose detector boundary differs
from the relevant input syndrome, even if its logical bit appears plausible.
`expected_boundary(detectors)` exposes that expected boundary. `parse` alone
is framing/projection only; replay consumers must use `validate_response`.
Both expose correction planes, their detector boundary, iteration
modulo256 and native kernel cycles modulo65536. A transport owns the persistent
session; the codec neither opens hardware nor launches another controller.

ABIs are explicit, not inferred from packet lengths:

| ABI | Geometry | Correction channel widths NS/EW/UD/diagNS/diagEW/hook | Response |
|---|---|---|---|
| `helios-circuit-original/1` |16x7x15|105/106/112/98/97/84|1143 bytes|
| `helios-circuit-nvidia-xv/1` |16x7x15|105/106/112/98/97/98|1158 bytes|

Both responses have three header bytes: uint8 iterations, uint16 big-endian
kernel cycles. Each of15 correction planes is serialized MSB first; original
602-bit planes occupy76bytes, with six **low** padding bits. Adapted616-bit
planes occupy77bytes exactly. `unpack_response(response,Geometry(15,ORIGINAL_ABI))`
parses actual original diagonal framing but makes **no** NVIDIA mapping claim.
The legacy618-byte NS/EW/UD parser is incompatible with both ABIs.
The compiled `circuit-serializer-framing` check exercises the actual RTL
serializer at widths602 and616, including highest/lowest bits and low padding.

Adapted requests are212bytes: `01 02` followed by15 planes of14bytes, little
endian (bit `i*7+j`); planes arrive increasing k and shift into the systolic
PU array. Do not prepend per-plane headers or reverse temporal order.

## Reproduction

Use the flake's `circuit` shell for Python/Stim, tools, and Xilinx2025.1. No GPU,
physical device, old site SDK installation, or shared infrastructure edits are
needed. The Doctor and tool-wrapper inputs are portable published revisions;
the Coyote/application ABI is retained from this checkout's existing pin.

```sh
nix build .#checks.x86_64-linux.circuit-codec --cores 8 --max-jobs 1
nix develop .#circuit --command python scripts/prove_nvidia_mapping.py \
  --bundle /absolute/path/to/d15_e1.00e-03_n10000-residuals.npz \
  --generator /absolute/path/to/b116-memory_circuit.py --out .build/nvidia-mapping
scratch=/scratch/$USER/helios-d15
mkdir -p "$scratch"
nix build .#helios-d15-nvidia-xv-circuit-v80-sim \
  --out-link "$scratch/runtime" --cores 8 --max-jobs 1
nix build .#helios-d15-nvidia-xv-circuit-v80-user-synth \
  --out-link "$scratch/user-synth" --cores 8 --max-jobs 1
```

Keep every new native workspace, mass command log, cache and waveform/trace
under local scratch, never an NFS worktree. Only compact results, manifests and
pointers belong in the worktree. Long builds should use the coordinator's
durable background-job facility and immutable
`git+file://...?...rev=COMMIT` input when source edits continue.
The synthesis target builds the real Coyote USER application checkpoint and
reports, not placement/routing/images. `reports/helios/user_utilization.rpt`
distinguishes total LUTs, LUT logic, LUT memory and registers; the hierarchical
report identifies Helios versus application adapters/debug logic. Shell/static
are outside that checkpoint, **not zero**. There is no post-route or
physical-frequency claim.

Each runtime exports `helios/{graph-manifest.json,source-sha256.txt,runtime-manifest.json,CMakeCache.txt}`.
Vivado and xelab are bounded to8threads; no waveform logging is requested.
XSim can still create a large static-debug-metadata WDB even with no event
logging; keep it on scratch. XSim2025.1 does not expose a
`close_wave_database` Tcl command. The realized
simulation `SIM_CLOCK_PERIOD=4ns` is250MHz, not the V80 hardware profile's clock.
Confirm the generated package constants/cache when collecting results.

`scripts/check_circuit_runtime.py` runs under qerror's pinned `xsim` shell,
using its public `XdbConfig`/`XdbTransport`; pass a fresh owned config, the proof
map, and the coordinator's stored-DEM directed fixture JSON. By default it
runs empty +4 nonempty pilot cases (both boundaries, diagonal and hook); `--all`
runs the full set. It checks prediction, complete correction boundary, native
32bit versus wire16bit counts, overflow status and AXIS service observations.
The runner is not a full residual-corpus LER harness; qerror owns that work.

Native kernel count resets to1 in MEASUREMENT_LOADING, increments only in
GROW/MERGE/PEELING and excludes ingest, serialization, DMA and host operations.
The guarded simulation observer additionally measures inclusive edges from
first AXIS RX handshake to final AXIS TX handshake with tlast; this includes
serialization and stream backpressure but not physical PCIe timing. It also
records native byte-service time and32bit kernel count/low16-overflow flag.
CLI sim-time differences are **not** substituted for these boundaries because
polling advances idle time. Overflow flags are observed; no upper bits are
inferred from the wire. The observer is simulation-only, explicitly excluded
from USER synthesis, and its source is included in the RTL hash inventory.
