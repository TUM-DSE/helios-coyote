# Helios builds

Details of the flake outputs behind the README's Building section.

## Package names

Standalone hardware packages exist per code distance (3, 5, 7, …, 21) and
noise model:

- `helios-d<d>-{phenom,circuit}-{v80,u280}`: standalone Helios images;
- `helios-d<d>-{phenom,circuit}-{v80,u280}-sim`: packaged simulations;
- `helios-d<d>-{phenom,circuit}-u280-static`: U280 static stage.

The QShell builds exist for fewer configurations:

- `helios-d{3,9,13}-circuit-qshell-v80-app` and
  `helios-d3-phenom-qshell-v80-app`: Helios as a QShell V80 application;
- `helios-d{3,9,13}-{phenom,circuit}-qshell-u280-integrated`: U280 full image
  of the static design, QShell and Helios.

`helios-d<d>-v80`, `helios-d<d>-u280` and their `-sim`/`-static` names are
phenom aliases; `helios-v80`, `helios-u280`, … are d3 phenom aliases;
`helios-qshell-v80-app` and `helios-qshell-u280-integrated` are d3 phenom
aliases of the QShell builds. Board names (`u280`, `v80`) name hardware and
simulation packages, platform names (`ultrascale_plus`, `versal`) name driver
packages. `nix flake show` lists every output.

## Intermediate stages

The standalone images expose `-synth` and `-routed` stages, the U280 images
also `-elaboration`; the d3 QShell applications expose `-app-synth` and
`-app-routed`. Build them with `-o result-<stage>` to keep a GC root and
reuse them for the next stage.

## U280 integrated image

```bash
nix build -L .#helios-d3-phenom-qshell-u280-integrated
```

Imports Coyote's routed static checkpoint, synthesizes QShell/Aurora and
Helios config 0, links all three and implements them in one pass. The result
is a full `.bit`/`.ltx` image, not an application partial, and cannot replace
an application at runtime.

## V80 application

`helios-d<d>-*-qshell-v80-app` is a `BUILD_APP=1` package routed against the
QShell V80 shell of the pinned QShell revision, which it builds if needed. The
shell must be resident on the board before the application partial is loaded.

The application handles one QSH2 record per request. Its adapter validates
and removes the 48-byte ABI-2 header before the unchanged Helios wrapper, and
emits a correction record with the exact response length, correction schema,
swapped endpoints and the route identity preserved. The circuit-noise path
also has a multi-beat adapter for larger distances.

## Mixed V80 configurations

`helios-mixed-qshell-v80-app` is one application configuration for the
three-region packed-return QShell shell (`qshell-v80-regions-packed-shell` in QShell):

| Region | Application |
| --- | --- |
| 0 | Helios d=3, circuit noise |
| 1 | QShell loopback |
| 2 | Helios d=13, circuit noise |

`helios-mixed-decoders-qshell-v80-app` puts Helios d=9 in region 1 instead.
Each region has its own source directory, synthesis project and distance
header; the region envelopes come from QShell's region layout.

```bash
nix build -L .#helios-mixed-qshell-hw-source   # sources only
nix build -L .#helios-mixed-qshell-v80-app     # every region, against the shell
```

Both need `qshell mixed-replay
--packed-return`. The single-region packed applications are
`helios-d{3,9,13}-circuit-qshell-v80-packed-app` against
`qshell-v80-packed-shell`. A configuration is validated as a whole; partials
from different parent shells do not mix.

The three-slot set used by the `v80-multislot` example and hardware test is
`qshell-v80-multislot-shell` with the `qshell-v80-multislot-slots-*`
application sets.

## Native-wide d3 oracle

```bash
nix build -L .#checks.x86_64-linux.qshell-native-application
```

Compares all 4096 12-bit d3 syndrome patterns of the native-wide application
with the byte-serial application on the actual circuit RTL, including
response backpressure and reset recovery. A native request is
`01 02 s0 s1 s2`; the low nibbles of `s0..s2` carry syndrome bits `[3:0]`,
`[7:4]`, `[11:8]` of separate rounds. The check output keeps the framed
request/response fixtures and the source, tool and configuration hashes.

## Host runner

```bash
nix run .#helios-host -- --qshell \
  --distance 3 --noise-model phenom \
  --context 4660 --round 1 --route 1 \
  --source-endpoint 10 --decoder-endpoint 20 --route-version 1 \
  --input-hex 01020304 --verbose
```

Generates and decodes QShell records for the application.

## Exported clock check

```bash
nix build .#helios-d9-v80-export-clock-check
```

Checks the d9 V80 shell's exported 250 MHz clock settings. It depends on the
full parent shell and may build it; it does not check routed timing.
