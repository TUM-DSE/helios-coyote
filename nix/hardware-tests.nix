# Golden image configurations (examples) and the hardware tests that run
# exactly those images. Expected results come from RTL simulation of the
# region sources built into the partials.
{
  pkgs,
  lib,
  # lib.<system> of the QShell revision that provides mkExample/mkHardwareTest.
  qshellTests,
  # mkMultislotV80 { } of this flake: the three-slot shell and its sets.
  multislot,
  # mkMultislotV80 { a72 = true; }: the same slots on a static with the A72,
  # its boot image and the A72's Linux software.
  multislotA72,
  # Single-slot QShell V80 shell and the circuit Helios d9 application on it.
  singleSlotShell,
  singleSlotD9,
  # The same d9 application with forwarded (uncredited) host streams.
  singleSlotD9Forward,
  singleSlotD9Source,
  # Helios d9 behind the QShell peer dispatcher and its partner image.
  peerHeliosD9,
  peerHeliosD9Source,
  peerPartner,
  drivers ? { },
}:
let
  helios = {
    syndromeSchema = 65537;
    correctionSchema = 65538;
  };
  loopbackSchema = qshellTests.abi.schemas.opaque_loopback;

  # Verilator simulation of one region's application with the QSH2 record
  # testbench; its responses are the expected results.
  simulate =
    {
      name,
      hdl,
      loopback ? false,
      includes ? [ ],
      requests,
      stallPercent ? 40,
      gapPercent ? 25,
    }:
    let
      heliosSources = [
        "design/channels/neighbor_link_internal_v2.v"
        "design/generics/plane_status_reducer.sv"
        "design/generics/tree_compare_solver.sv"
        "design/generics/fifo_fwft.v"
        "design/channels/serdes.sv"
        "design/pe/processing_unit_single_FPGA_v2.v"
        "design/stage_controller/control_node_single_FPGA.v"
        "design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv"
        "design/wrappers/Helios_single_FPGA_core.v"
        "qshell_record_first_beat.sv"
        "qshell_record_parser.sv"
        "helios_coyote_wrapper.sv"
        "helios_native_wide_core.sv"
        "helios_qshell_streaming_adapter.sv"
        "helios_qshell_wrapper.sv"
      ];
      sources =
        if loopback then
          [
            "${hdl}/qshell_loopback_service.sv"
            "${hdl}/qshell_service_slot_0.sv"
          ]
        else
          map (f: "${hdl}/${f}") heliosSources;
      includeDirs =
        includes
        ++ lib.optionals (!loopback) [
          hdl
          "${hdl}/design/channels"
          "${hdl}/design/generics"
          "${hdl}/design/pe"
          "${hdl}/design/stage_controller"
          "${hdl}/design/wrappers"
        ];
    in
    pkgs.runCommand "helios-hardware-test-expected-${name}"
      {
        nativeBuildInputs = [
          pkgs.verilator
          pkgs.python3
          pkgs.gnumake
          pkgs.stdenv.cc
          pkgs.xz
        ];
      }
      ''
        set -euo pipefail
        mkdir -p "$out"
        verilator --binary --timing --assert --build-jobs 8 -Wno-fatal \
          ${lib.optionalString loopback "+define+LOOPBACK"} \
          --top-module qshell_app_record_tb --Mdir build \
          ${lib.concatMapStringsSep " " (i: "-I${i}") includeDirs} \
          ${lib.concatStringsSep " " sources} ${../hw/tests/qshell_app_record_tb.sv} \
          > build.log 2>&1 || { cat build.log; exit 1; }
        case ${requests} in
          *.xz) xz -dc ${requests} > requests.hex ;;
          *) cp ${requests} requests.hex ;;
        esac
        build/Vqshell_app_record_tb +input=requests.hex +output="$out/expected.hex" \
          +report="$out/report.txt" +seed=1 +stall_pct=${toString stallPercent} \
          +gap_pct=${toString gapPercent} > "$out/simulation.log"
        grep -q RECORD_TB_DONE "$out/simulation.log"
        cp requests.hex "$out/requests.hex"
        [ "$(wc -l < "$out/requests.hex")" = "$(wc -l < "$out/expected.hex")" ]
      '';

  # Sources of each application as built into the multi-slot partials.
  regionHdl =
    set: region: part:
    "${
      multislot.placementSources.${set}
    }/src/app/region_${toString region}/source_${toString part}/hdl";
  application =
    sim: stream:
    stream
    // {
      requests = "${sim}/requests.hex";
      expected = "${sim}/expected.hex";
    };
  requestsOf = sim: "${sim}/requests.hex";

  d3Sim = simulate {
    name = "d3";
    hdl = regionHdl "slots-d3-d9-lb" 0 0;
    requests = ../tests/hardware/d3-requests.hex;
  };
  d9Sim = simulate {
    name = "d9";
    hdl = regionHdl "slots-d3-d9-lb" 1 0;
    requests = ../tests/hardware/d9-requests.hex;
  };
  loopbackSim = simulate {
    name = "loopback";
    hdl = regionHdl "slots-d3-d9-lb" 2 0;
    includes = [ (regionHdl "slots-d3-d9-lb" 2 1) ];
    loopback = true;
    requests = ../tests/hardware/loopback-requests.hex;
  };
  # The latency corpus: 50,000 SI1000 p = 0.001 d = 9 shots (8 rounds).
  d9LatencySim = simulate {
    name = "d9-latency";
    hdl = regionHdl "slots-d3-d9-lb" 1 0;
    requests = ../tests/hardware/d9-si1000-p0.001-requests.hex.xz;
    stallPercent = 10;
    gapPercent = 10;
  };
  d9SingleSlotLatencySim = simulate {
    name = "d9-single-slot-latency";
    hdl = "${singleSlotD9Source}/src/qshell/hdl";
    requests = ../tests/hardware/d9-si1000-p0.001-requests.hex.xz;
    stallPercent = 10;
    gapPercent = 10;
  };

  d9PeerSim = simulate {
    name = "d9-peer";
    hdl = "${peerHeliosD9Source}/src/qshell/hdl";
    requests = ../tests/hardware/d9-si1000-p0.001-requests.hex.xz;
    stallPercent = 10;
    gapPercent = 10;
  };

  placementSets = [
    "slots-lb-d3-d9"
    "slots-d3-lb-d3"
    "slots-d3-d9-lb"
  ];
  placementApps = {
    slots-lb-d3-d9 = [
      "loopback"
      "d3"
      "d9"
    ];
    slots-d3-lb-d3 = [
      "d3"
      "loopback"
      "d3"
    ];
    slots-d3-d9-lb = [
      "d3"
      "d9"
      "loopback"
    ];
  };

  # The A72's view of the A72 multi-slot shell: expected registers from the
  # shell's configuration, and a Linux with the slot poller.
  a72View = "${pkgs.python3}/bin/python3 -I ${../tests/hardware/a72_shell_view.py}";
  a72Expected = pkgs.runCommand "helios-a72-multislot-expected" { } ''
    mkdir -p "$out"
    ${a72View} expected ${multislotA72.shell}/export.cmake "$out/shell"
    printf 'POLL_STARTED addresses=3\n' > "$out/poll.status"
    {
      echo "running-at-collect yes"
      echo "poll ${pollAddress.slot1} stopped=collector errors=0"
      echo "poll ${pollAddress.slot2} stopped=collector errors=0"
      echo "poll ${pollAddress.regions} stopped=collector errors=0 value=0x3 changed=0"
    } > "$out/poll.result"
  '';
  a72Poller = multislotA72.a72CrossStatic.stdenv.mkDerivation {
    name = "a72-slot-poll";
    dontUnpack = true;
    src = ../tests/hardware/a72_slot_poll.c;
    buildPhase = "$CC -static -O2 -Wall -Werror -o a72_slot_poll $src";
    installPhase = "install -Dm0755 a72_slot_poll $out/bin/a72_slot_poll";
  };
  a72Linux =
    let
      inherit (multislotA72.a72Software) kernel linuxDtb initramfs;
    in
    pkgs.runCommand "helios-a72-multislot-linux" { } ''
      mkdir -p "$out"
      ln -s ${kernel}/Image "$out/Image"
      ln -s ${linuxDtb}/v80-coyote-apu-linux.dtb "$out/v80-coyote-apu-linux.dtb"
      echo "file /usr/bin/a72_slot_poll ${a72Poller}/bin/a72_slot_poll 0755 0 0" > extra.list
      ${kernel}/bin/gen_init_cpio extra.list > extra.cpio
      cat ${initramfs}/initramfs.cpio extra.cpio > "$out/initramfs.cpio"
    '';
  # Slot i's Coyote control block on the A72: large-page TLB at
  # 0x4_0010_0000 + 0x40000 i, small-page TLB 0x10000 above.
  slotTlbs = lib.concatMap (
    i:
    let
      base = 17179869184 + 1048576 + 262144 * i;
    in
    [
      base
      (base + 65536)
    ]
  ) (lib.range 0 2);
  hex = n: "0x${lib.toLower (lib.toHexString n)}";
  pollAddress = {
    slot1 = hex (builtins.elemAt slotTlbs 3);
    slot2 = hex (builtins.elemAt slotTlbs 5);
    # N_REGIONS of the shell registers: constant 3.
    regions = "0x400000010";
  };
  shellRegisters = lib.genList (n: hex (17179869184 + 8 * n)) 13;
  a72ReadCommand = lib.concatStringsSep "; " (
    map (a: "echo SHELL ${a} $(devmem ${a} 64)") shellRegisters
    ++ map (a: "echo QSHELL ${a} $(devmem ${a} 64)") [
      "0x400001000"
      "0x400001008"
    ]
    ++ map (a: "echo TLB ${hex a} $(devmem ${hex a} 32)") slotTlbs
  );
  a72Registers = name: {
    inherit name;
    console = {
      command = a72ReadCommand;
      process = [
        "${pkgs.python3}/bin/python3"
        "-I"
        "${../tests/hardware/a72_shell_view.py}"
        "registers"
      ];
      outputs.registers = "${a72Expected}/shell.registers";
      timeoutSeconds = 120;
    };
  };
  a72PollFiles = "/tmp/a72-poll";

  examples = {
    helios-d9 = qshellTests.mkExample {
      name = "helios-d9";
      description = "Single-slot QShell V80 shell with circuit Helios d9 in region 0";
      images = {
        shell = singleSlotShell;
        d9 = singleSlotD9;
      };
    };
    helios-d9-forward = qshellTests.mkExample {
      name = "helios-d9-forward";
      description = "Single-slot QShell V80 shell, circuit Helios d9 with forwarded host streams";
      images = {
        shell = singleSlotShell;
        d9 = singleSlotD9Forward;
      };
    };
    v80-multislot = qshellTests.mkExample {
      name = "v80-multislot";
      description = "Three-slot QShell V80 shell (d3, d9, loopback) and its per-slot applications";
      images = {
        shell = multislot.shell;
      }
      // lib.genAttrs placementSets (set: multislot.applications.${set});
    };
    v80-multislot-a72 = qshellTests.mkExample {
      name = "v80-multislot-a72";
      description = lib.concatStrings [
        "Three-slot QShell V80 shell (d3, d9, loopback) on a static with the A72,"
        " and its A72 boot image"
      ];
      images.shell = multislotA72.shell;
      extras.boot-image = multislotA72.bootImage;
    };
    v80-aurora-peer-helios-d9 = qshellTests.mkExample {
      name = "v80-aurora-peer-helios-d9";
      description = "Helios d9 behind the QShell peer dispatcher and the V80 peer partner image";
      images = {
        helios-d9 = peerHeliosD9;
        partner = peerPartner;
      };
    };
  };

  # One partial per (region, application); the first set providing it wins.
  multislotPartials = lib.attrValues (
    lib.foldl' (
      acc: set:
      acc
      // lib.listToAttrs (
        lib.filter (entry: !(acc ? ${entry.name})) (
          lib.imap0 (region: app: {
            name = "${toString region}-${app}";
            value = {
              image = "multislot";
              inherit region;
              application = app;
              package = multislot.applications.${set};
            };
          }) placementApps.${set}
        )
      )
    ) { } placementSets
  );

  multislotApplications = {
    d3 = application d3Sim (helios // { responseBound = 57; });
    d9 = application d9Sim (helios // { responseBound = 276; });
    loopback = application loopbackSim {
      syndromeSchema = loopbackSchema;
      correctionSchema = loopbackSchema;
      responseBound = 112;
    };
  };

  hardwareTests = {
    # The multi-slot shell with the A72 (the A72 + QShell slots session):
    # the A72 boots Linux and reads the shell registers, QShell's control
    # identity and the slot TLB windows; the host decodes on all three slots
    # byte for byte; slot 0 reloads its d3 partial under traffic while the
    # A72 polls the other slots' TLB windows and a shell register, which must
    # keep answering; the A72's reads are the same afterwards.
    v80-multislot-a72 = qshellTests.mkHardwareTest {
      name = "v80-multislot-a72";
      board = "v80";
      inherit drivers;
      images.a72 = {
        example = examples.v80-multislot-a72;
        image = "shell";
        regions = 3;
        pdi = "${multislotA72.bootImage}/bitstreams/cyt_top_apu.pdi";
        apu = {
          linux = a72Linux;
          inherit (multislotA72.a72Software) bootTool;
        };
        # Shell probe, channels and regions through host BAR4.
        identity = {
          bar = 4;
          offset = "0x0";
          words = "${a72Expected}/shell.identity";
        };
      };
      applications = multislotApplications;
      partials = lib.imap0 (region: app: {
        image = "a72";
        inherit region;
        application = app;
        package = multislotA72.shell;
      }) placementApps.slots-d3-d9-lb;
      steps = [
        (a72Registers "a72-registers")
        {
          name = "place-d3-d9-lb";
          place = placementApps.slots-d3-d9-lb;
        }
        {
          name = "a72-poll-start";
          console = {
            command = lib.concatStringsSep " " [
              "rm -f ${a72PollFiles}.stop ${a72PollFiles}.done;"
              "( a72_slot_poll ${a72PollFiles}.stop 900"
              "${pollAddress.slot1}:32 ${pollAddress.slot2}:32 ${pollAddress.regions}:64:0x3"
              "> ${a72PollFiles}.out 2>&1; touch ${a72PollFiles}.done ) > /dev/null 2>&1 &"
              "sleep 2; test ! -e ${a72PollFiles}.done && echo POLL_STARTED addresses=3"
            ];
            process = [
              "${pkgs.python3}/bin/python3"
              "-I"
              "${../tests/hardware/a72_shell_view.py}"
              "poll-started"
            ];
            outputs.status = "${a72Expected}/poll.status";
            timeoutSeconds = 60;
          };
        }
        {
          name = "swap-slot-0-reload-d3";
          swap = {
            base = placementApps.slots-d3-d9-lb;
            region = 0;
            application = "d3";
            repeat = 2048;
          };
        }
        {
          name = "a72-poll-collect";
          console = {
            command = lib.concatStringsSep " " [
              "if test -e ${a72PollFiles}.done; then r=no; else r=yes; fi;"
              "echo POLL_RUNNING_AT_COLLECT $r; touch ${a72PollFiles}.stop; i=0;"
              "while test ! -e ${a72PollFiles}.done && test $i -lt 60;"
              "do sleep 1; i=$((i+1)); done;"
              "cat ${a72PollFiles}.out"
            ];
            process = [
              "${pkgs.python3}/bin/python3"
              "-I"
              "${../tests/hardware/a72_shell_view.py}"
              "poll"
            ];
            outputs.result = "${a72Expected}/poll.result";
            timeoutSeconds = 120;
          };
        }
        (a72Registers "a72-registers-after")
      ];
    };

    # Every decoder in every slot it fits, a live slot swap with traffic on
    # the other slots, and d9 latency against the single-slot baseline.
    v80-multislot = qshellTests.mkHardwareTest {
      name = "v80-multislot";
      board = "v80";
      inherit drivers;
      images = {
        multislot = {
          example = examples.v80-multislot;
          image = "shell";
          regions = 3;
        };
        single-slot = {
          example = examples.helios-d9;
          image = "shell";
          regions = 1;
          # The single-slot shell links Coyote's shipped V80 static, which has
          # no C2H CRC generator: host C2H traffic sets exactly this pair.
          qdmaKnown = {
            C2H_ERR_STAT = "0x40";
            C2H_FATAL_ERR_STAT = "0x40000";
          };
        };
      };
      applications = multislotApplications;
      partials = multislotPartials ++ [
        {
          image = "single-slot";
          region = 0;
          application = "d9";
          package = singleSlotD9;
        }
      ];
      steps = [
        {
          name = "place-d3-lb-lb";
          image = "multislot";
          place = [
            "d3"
            "loopback"
            "loopback"
          ];
        }
        {
          name = "place-d3-d3-lb";
          place = [
            "d3"
            "d3"
            "loopback"
          ];
        }
        {
          name = "place-d3-d3-d3";
          place = [
            "d3"
            "d3"
            "d3"
          ];
        }
        {
          name = "place-lb-d3-d3";
          place = [
            "loopback"
            "d3"
            "d3"
          ];
        }
        {
          name = "place-lb-d9-d3";
          place = [
            "loopback"
            "d9"
            "d3"
          ];
        }
        {
          name = "place-lb-d9-d9";
          place = [
            "loopback"
            "d9"
            "d9"
          ];
        }
        {
          name = "swap-slot-1-to-d9";
          swap = {
            base = [
              "d3"
              "loopback"
              "d9"
            ];
            region = 1;
            application = "d9";
            repeat = 2048;
          };
        }
        {
          name = "d9-latency-multislot";
          latency = {
            place = [
              "d3"
              "d9"
              "d9"
            ];
            region = 1;
            # Bounded on both sides: the single-slot baseline below runs the
            # same mode.
            mode = "bounded";
            payloads = requestsOf d9LatencySim;
            expected = "${d9LatencySim}/expected.hex";
            records = 50000;
            baseline = "d9-latency-single-slot";
          };
        }
        {
          name = "d9-latency-single-slot";
          image = "single-slot";
          latency = {
            place = [ "d9" ];
            region = 0;
            setup = "replay";
            mode = "bounded";
            payloads = requestsOf d9SingleSlotLatencySim;
            expected = "${d9SingleSlotLatencySim}/expected.hex";
            records = 50000;
          };
        }
      ];
    };

    # Single-slot d9 with credited (Coyote's per-vFPGA credits) and forwarded
    # host streams in its wrapper, on the same shell, in both scheduler modes.
    v80-single-slot-forward =
      let
        d9 = application d9SingleSlotLatencySim (helios // { responseBound = 276; });
        latency = app: mode: extra: {
          name = "${app}-${mode}";
          latency = {
            place = [ app ];
            region = 0;
            setup = "replay";
            inherit mode;
            payloads = requestsOf d9SingleSlotLatencySim;
            expected = "${d9SingleSlotLatencySim}/expected.hex";
            records = 50000;
          }
          // extra;
        };
      in
      qshellTests.mkHardwareTest {
        name = "v80-single-slot-forward";
        board = "v80";
        inherit drivers;
        images.single-slot = {
          example = examples.helios-d9-forward;
          image = "shell";
          regions = 1;
          # Coyote's shipped V80 static (no C2H CRC generator), as above.
          qdmaKnown = {
            C2H_ERR_STAT = "0x40";
            C2H_FATAL_ERR_STAT = "0x40000";
          };
        };
        applications = {
          inherit d9;
          d9-forward = d9;
        };
        partials = [
          {
            image = "single-slot";
            region = 0;
            application = "d9";
            package = singleSlotD9;
          }
          {
            image = "single-slot";
            region = 0;
            application = "d9-forward";
            package = singleSlotD9Forward;
          }
        ];
        steps = [
          ((latency "d9" "exclusive" { }) // { image = "single-slot"; })
          (latency "d9-forward" "exclusive" { baseline = "d9-exclusive"; })
          (latency "d9-forward" "bounded" { baseline = "d9-bounded"; })
          (latency "d9" "bounded" { })
        ];
      };

    # The V80 Aurora peer link between two hosts: a link soak, then circuit
    # Helios d9 decoding over the link from the partner, once with one record
    # in flight (round trip) and once loaded (four contexts, window two).
    v80-peer = qshellTests.mkHardwareTest {
      name = "v80-peer";
      board = "v80";
      inherit drivers;
      images = {
        helios-d9 = {
          example = examples.v80-aurora-peer-helios-d9;
          image = "helios-d9";
        };
        partner = {
          example = examples.v80-aurora-peer-helios-d9;
          image = "partner";
          role = "partner";
          control = false;
        };
      };
      applications.d9 = application d9PeerSim (helios // { responseBound = 276; });
      partials = [ ];
      steps =
        let
          pair = {
            board = "helios-d9";
            partner = "partner";
          };
          decode =
            extra:
            pair
            // {
              application = "d9";
              payloads = requestsOf d9PeerSim;
              expected = "${d9PeerSim}/expected.hex";
              records = 50000;
            }
            // extra;
        in
        [
          {
            name = "link-soak";
            link = pair // {
              soakSeconds = 600;
            };
          }
          {
            name = "d9-round-trip";
            decode = decode { };
          }
          {
            name = "d9-loaded";
            decode = decode {
              contexts = 4;
              window = 2;
            };
          }
        ];
    };
  };
in
{
  inherit examples hardwareTests;
  simulations = {
    inherit
      d3Sim
      d9Sim
      loopbackSim
      d9LatencySim
      d9SingleSlotLatencySim
      d9PeerSim
      ;
  };
}
