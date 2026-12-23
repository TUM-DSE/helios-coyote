# Selectable window ends and sliding-window decoding

QShell can forward residual syndromes between the decoding windows of a
stream (QShell `docs/windowed-decoding.md`). A sliding window needs a decoding
graph whose temporal faces differ from Helios's fixed block:

| Window | Past face (below the first layer) | Future face (above the last layer) |
|---|---|---|
| Helios default | boundary | no edges |
| First and middle windows | no edges (committed layers are dropped) | boundary |
| Last window, whole shot | no edges | no edges |

## Core option `WINDOW_ENDS`

`WINDOW_ENDS` is a parameter of the circuit-noise `Helios_single_FPGA`,
`single_FPGA_decoding_graph_dynamic_rsc`, `unified_controller` and
`helios_native_wide_core`. It defaults to 0, which builds the decoder as
before.

With `WINDOW_ENDS=1` each request selects its faces in the start byte:
`START_DECODING_MSG | ends << 2`, where `ends` is {future face open, past
face closed}. The plain start byte `0x01` selects the default faces, so
existing requests decode unchanged. The selection is held from the start
message until the response is read out; the links take their face types in
`STAGE_PARAMETERS_LOADING`, as they already take their weights. Only the
vertical links of the two faces change:

- past face closed: the `k=0` DOWN links have no edge. Their correction
  readout would then read nothing, so a relay register reads the vertical
  corrections from the link above instead, in the same round order.
- future face open: the `k=U` UP links become boundary edges.

The diagonal and hook links at both faces keep no edges. On the Stim
`surface_code:rotated_memory_z` SI1000 detector error model (d=5), every
error that crosses a window's future face flips exactly one detector of the
window's last layer, every such detector has one, and none flips the
observable. So an open vertical link per node represents all of them; extra
diagonal or hook boundary links would only duplicate it. The corrections of
the future-face links are not read out: they lie in the window's buffer and
are never committed.

The decoding graph is otherwise unchanged. Its hook links are not the SI1000
hooks (72 SI1000 signatures are missing at d=5 and 9 rounds, 36 graph hooks
have no SI1000 error) and its weights are uniform, for every face selection.

## Window adapter

`helios_qshell_window_adapter` serves one window per QShell record. It sends
the window to `helios_native_wide_core` with a closed past face and, unless
the window is the stream's last, an open future face. From the native
corrections it computes, for the window's first `COMMIT_LAYERS` layers:

- the observable flip of the committed corrections, returned as an X flip of
  Pauli-frame bit 0;
- the residual syndromes: each committed edge from the last committed layer
  into the next one flips that next-layer detector, which is the first layer
  of the stream's next window.

It returns a `pauli_frame_xor` record with these as one frame entry and
residual words of the next window request. Commit selection, translation and
residuals live only in this adapter; the core keeps no state between windows.
The request and correction formats are in the module header.

## Checks and experiment

- `checks.window-ends`: with the option on, start bytes selecting the default
  faces give byte-identical responses (including cycle counts) to the build
  without it, on 2,000 random d5 requests. Closed/closed and closed/open
  responses explain their syndromes (all layers, or all but the last with an
  open future face).
- `helios-window-peer-window` (10 layers, 5 committed) and
  `helios-window-peer-whole` (20 layers) are Verilator models of the adapter
  for QShell's `tools/windowed-decoding/windowed_decoding.py --decoder helios`.
  That tool checks every window's native corrections against its syndrome and
  recomputes the adapter's translation.
