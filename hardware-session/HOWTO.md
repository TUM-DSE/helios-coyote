# QShell multi-slot V80: build a shell, build apps per slot, deploy and swap

Draft for later inclusion in the QShell repository (`docs/`). Paths below are
local to this workspace; in the repository they become flake outputs.

## 1. Concepts

- The **shell** is Coyote's static region (shipped V80 checkpoint, 333 MHz control
  clock) plus the dynamic region with QShell (250 MHz) and three reconfigurable
  **slots** (vFPGA regions): slot 0 small, slot 1 medium, slot 2 large. Slot
  geometry comes from `qshell.lib.x86_64-linux.regionConfigurations.v80`.
- A shell build also produces one initial partial per slot
  (`bitstreams/config_0/vfpga_c0_<slot>.pdi`). Its `cyt_top.pdi` is the full device
  image.
- An **app package** is built with the standard Coyote app flow against one exact
  shell package (`shellPackage = shell`). It links every slot's application into the
  shell's routing-locked checkpoint and emits one partial per slot. A partial only
  fits the slot it was built for and only the shell it was built against
  (`metadata/shell-compatibility-id` must equal the shell's
  `metadata/compatibility-id`).
- Which application sits in which slot is set by the app's hardware source tree:
  `src/app/region_<slot>/source_<n>` plus
  `-DQSHELL_APPLICATION_SOURCE_DIRS_<slot>:STRING=...` CMake flags.

What fits where (LUTs): d3 ≈ 8k (any slot), loopback (any slot), d9 ≈ 116k
(slots 1 and 2; slot 0 holds about 61k), d13 ≈ 380k (slot 2 only).

## 2. Build the shell

Example: the factory in `factory/flake.nix` (copy of the distributed-slots probe
factory; initial apps d3 / d9 / loopback in slots 0 / 1 / 2). QShell, Coyote and
Helios revisions are chosen with temporary `--override-input` (nothing committed):

```sh
cd .build/mixed-slot-v80/hw-multislot
nix build "path:$PWD/factory#populated-shell" $(cat overrides-v39.txt) \
  --no-write-lock-file --option builders '' --cores 16 --max-jobs 1 \
  --out-link shell-v39-result -L
```

`overrides-v39.txt` pins QShell `perf/qshell-distributed-slots-v39` db73a41,
Coyote `perf/v80-control-timing` df3a6d2, Helios `perf/wrapper-timing` 1e29c86.
Timing is warn-only in the build; read
`reports/config_0/shell_timing_summary_c0.rpt` yourself, or run
`python3 timing_gate.py <shell>` (hardware safety gate, see §4).

## 3. Build an app for a slot

`factory/flake.nix` defines `placementApps`: a list of three application names per
package, one per slot (`d3`, `d9`, `d13`, `loopback`). `mkPlacementSource` copies
each application's unchanged region tree from the Helios mixed sources into the
requested slot and writes the matching CMake flags; the package is
`app-packaging.lib.mkCoyoteAppPackage { shellPackage = shell; hwSource = ...; }`.

```sh
nix build "path:$PWD/factory#slots-lb-d3-d9"  $(cat overrides-v39.txt) --no-write-lock-file \
  --option builders '' --cores 16 --max-jobs 1 --out-link app-slots-lb-d3-d9 -L
nix build "path:$PWD/factory#slots-d3-lb-d3"  ...  --out-link app-slots-d3-lb-d3 -L
nix build "path:$PWD/factory#slots-d3-lb-d13" ...  --out-link app-slots-d3-lb-d13 -L   # d13 optional
```

To add a placement, add a line `name = [ app0 app1 app2 ];` to `placementApps`.
Every package rebuilds all three slots; one Vivado run per package. Check that
`metadata/shell-compatibility-id` equals the shell's compatibility id.

Coverage with the shell's own partials: d3 in 0/1/2, loopback in 0/1/2, d9 in 1/2,
d13 in 2.

## 4. Deploy and swap (amy V80 81:00.0, root port 80:01.1)

Use the session tooling; it does every step with guards and records results.

```sh
# on ian (or amy): validate artifacts, classify partials per slot, write the plan
roots/python/bin/python3 prepare.py --shell shell-v39-result \
  --app app-slots-lb-d3-d9 --app app-slots-d3-lb-d3 --app app-slots-d3-lb-d13 \
  --out sessions/<date>
bash session.sh --dry-run sessions/<date>          # no board: checks + printed commands
nix copy --to ssh://amy.dos $(roots/python/bin/python3 -c \
  'import json,sys; print(" ".join(json.load(open(sys.argv[1]))["copy_to_host"]))' sessions/<date>/plan.json)
ssh amy.dos 'bash /home/theo/research/qshell-project/.build/mixed-slot-v80/hw-multislot/session.sh \
  /home/theo/research/qshell-project/.build/mixed-slot-v80/hw-multislot/sessions/<date>'
```

What the session does, in order:

1. Preflight: hashes of every image, driver, tool, fixture and script; 81:00.0
   unbound; nothing else holds the endpoint; module `coyote_driver` not loaded by
   someone else (e1:00.0 belongs to another user and is never touched).
2. Static-clock gate (`timing_gate.py`): the shell's own routed timing summary
   (hash-checked against `metadata/artifacts.json`) must show the 333 MHz clock
   with setup WNS ≥ 0, 0 failing endpoints, clean hold, and clean 333↔250 MHz
   crossings. 250 MHz failures are allowed and logged. A failing static clock
   crashed hosts at driver probe (4n8ny6).
3. `fpgahog claim v80` (the EXIT trap always releases it).
4. `program-cli <shell>/bitstreams/cyt_top.pdi`, remove 80:01.1 and rescan only bus
   80, require DLActive+ and BARs 0/2/4 assigned.
5. Gate again, `insmod coyote_driver.ko`, wait for the binding, `qshell control-status`.
6. Load partials per slot and run all three slots byte-exact after every change:

   ```sh
   reconfigure-app --device 0 --vfpga <slot> <package>/bitstreams/config_0/vfpga_c0_<slot>.pdi
   qshell mixed-replay --manifest <config>.tsv --setup --packed-return --output out.jsonl
   ```

   `--setup` needs one stream per slot from 0 to the highest slot. Each manifest row:
   endpoint, slot, source, correction endpoint, capability, context, syndrome
   schema, correction schema, request file, expected file, response bound.
   `mixed-replay` fails on any byte difference; `check_results.py` re-checks the
   JSON output independently.
7. Live swap: install routes for all slots (`--setup --setup-only`), keep running
   batches on slots 0 and 2 (sparse manifest, no `--setup`), reconfigure slot 1 from
   loopback to d9, stop the traffic, then rerun all three slots with `--setup`.
8. d9 latency in slot 1: `qshell replay --endpoint 2 --capability-base 302 ...
   --packed-return --spin` over 50k SI1000 p=0.001 shots, byte-exact against the
   RTL responses, p50/p99 by `summarize_replay.py`; then the same on the single-slot
   dd7 shell with the pm01 d9 app (`replay --setup --spin`, legacy return).
9. Unload our driver, program the known-good 652nng image, rescan, check bindings,
   release the claim. On any failure or kernel trouble (AER, lockups, hung tasks,
   command timeouts) the session stops and does the same cleanup when it is safe.

## 5. Rebuild from GitHub (helios-coyote `feat/mixed-slot-v80`, PR #4)

The shell and the per-slot app sets are flake outputs of helios-coyote since
fe64652 (`nix/multislot-v80.nix`); QShell stays at the `develop` lock (14a4296):

```sh
U='git+ssh://git@github.com/TUM-DSE/helios-coyote?ref=feat/mixed-slot-v80&rev=<rev>'
nix build "$U#qshell-v80-multislot-shell"            --option builders '' --cores 8 --max-jobs 1
nix build "$U#qshell-v80-multislot-slots-lb-d3-d9"   --option builders '' --cores 8 --max-jobs 1
nix build "$U#qshell-v80-multislot-slots-d3-lb-d3"   ...
nix build "$U#qshell-v80-multislot-slots-d3-lb-d13"  ...   # does not route (SLL capacity in slot 2)
```

Compared with the tested packages (shell b80dz…, apps gz3pjy…, s6rq8…), `nix eval`
shows the opt/place/route/validate stages are identical (route
`q24fg1qf…-config_0-route`); the top-level derivations differ only in the
provenance strings `qshellRevision` (a733607 → 14a4296) and `heliosRevision`
(1e29c86 → fe64652). Rebuilding reruns only bitstream packaging from the same
routed checkpoint.

Rose sessions: `prepare.py --board rose --fpgahog-on-host
/nix/store/1v24r0adqyxllqc3fbpl3g0qk1881ac1-fpgahog-runtime-0.5.0 ...` (rose's
fpgahog state is v5; the store path exists only on rose and is checked there).
