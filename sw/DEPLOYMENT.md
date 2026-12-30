# Host protocol and deployment contract

The hardware source and its matching shell stay frozen when updating this host.
The deployment tools use the independently locked `deployment-coyote` and
`deployment-coyote-nix` inputs, `helios-host` the `host-coyote` input; FPGA
packages retain their existing source and shell inputs. Rebuild the C++ library and consumer together when changing
that dependency. The driver packages are the isolated per-platform drivers
(`coyote_driver_versal`, `coyote_driver_ultrascale_plus`). Without
`COYOTE_DEVICE_PREFIX`, the host library uses the device nodes that exist for the
selected device: `/dev/coyote_fpga_<n>_*` (legacy driver) or
`/dev/coyote_<family>_fpga_<n>_*` (isolated driver); it fails with a message if
neither or both exist. Set the prefix (`coyote_fpga`, `coyote_versal_fpga`,
`coyote_ultrascale_plus_fpga`) only to choose between both. The wrapper never changes IPC
permissions or the caller's umask. Operators must establish appropriate device,
mutex and hugepage access explicitly.

For the accepted circuit-d9 QSH2 application:

- Nine rounds of five measurement bytes =45 bytes; native START/MEASUREMENT
  framing gives47 bytes, and the48-byte QSH2 header gives95 bytes on the wire.
- Native response is210 bytes (iteration, big-endian16-bit counter,207 correction
  bytes); QSH2 response is258 bytes. A52-byte native request adapter capacity is
  not the actual request length. A320-byte aligned receive allocation is not the
 258-byte DMA descriptor. `--rx-window 0` now derives the exact length, and an
  explicit window must match it.
- `--qshell --noise-model circuit` is supported by the existing opaque native
  schemas0x00010001/0x00010002. Their historical phenomenological names are not a
  reason to invent new circuit schemas or reinterpret corrections as Pauli XOR.
- `--route-version 0` is for the reset empty-route slot0 pass-through smoke only.
  It is not universal: a configured route must use its actual active version;
  the existing expected-version default1 remains unchanged.

Example arguments: `--qshell --distance 9 --noise-model circuit --route-version 0
--rx-window 258 --input-hex <45-measurement-bytes> --output-file capture.bin
--verbose`. Use through the consuming Nix environment and only with an explicitly
owned compatible programmed device. Existing matching images can qualify these
host changes without rebuilding the FPGA. Prior runs with different host descriptor
or parsing behavior do not establish runtime acceptance of the changed host.

The transport initializes RX with0xa5, preserves every descriptor byte including
valid trailing zeros, and prints complete raw hex and read/write/transfer
completion counts on completion or timeout. The CLI writes raw capture **before**
identity/protocol parsing and checks complete native correction geometry.
Sentinel bytes are diagnostics, not a hardware byte-count register:0xa5 may be
valid payload and its presence alone cannot prove a short DMA. Compare the full
record with a known directed expectation when qualifying hardware.

A timeout permanently poisons that transport object against another submission.
It does not add hardware queue cancellation or make process restart/context
recycling safe. Stop all requests until the operator establishes a fresh matching
hardware/DMA epoch; software unpin, queued-work drain and normal object teardown
are not proof that a pending device descriptor retired. The successful recovery
used identical full shell + no-reset partial programming and separately scoped
PCI reset/readiness recovery. SBR alone is not a proven dynamic-FIFO flush.
A general safe timeout cleanup/cancellation protocol remains a known limitation.

The accepted directed records (zero and hook-pair measurements[0]=0x10/[5]=0x20)
produced207 zero correction bytes or correction[0]=1 followed by206 zeros,
respectively. They do not prove arbitrary-syndrome/Stim/LER qualification.
Decoder counters15/24 are internal intervals, not host/QShell end-to-end latency.
Resident-control all-ones identity rejection is unresolved; no address/schema/RTL
workaround or fabricated counter reading is part of this host integration.
