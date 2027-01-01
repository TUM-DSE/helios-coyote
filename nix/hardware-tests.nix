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
  # Single-slot QShell V80 shell and the circuit Helios d9 application on it.
  singleSlotShell,
  singleSlotD9,
  singleSlotD9Source,
  # Helios d9 behind the QShell peer dispatcher and its partner image.
  peerHeliosD9,
  peerHeliosD9Source,
  peerPartner,
  drivers ? { },
  # Revision recorded in the catalog's decoder contracts.
  sourceRevision ? "0000000",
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

  examples = {
    helios-d9 = qshellTests.mkExample {
      name = "helios-d9";
      description = "Single-slot QShell V80 shell with circuit Helios d9 in region 0";
      images = {
        shell = singleSlotShell;
        d9 = singleSlotD9;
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

  # The decoders of the three-slot shell for qshelld: each with the per-slot
  # images of the placement sets that hold it.
  partialsOf =
    app:
    let
      holding = lib.filter (p: p.application == app) multislotPartials;
    in
    map (p: { inherit (p) region package; }) holding;
  heliosContract =
    distance: syndromeBytes: correctionBytes:
    qshellTests.decoderContract {
      serviceName = "helios-d${toString distance}-circuit";
      family = "helios";
      codeFamily = "surface_code";
      problemSizes = [ distance ];
      decoderClass = "helios";
      syndromeSchema = helios.syndromeSchema;
      syndromeSchemaName = "helios-circuit-syndrome";
      inherit syndromeBytes correctionBytes sourceRevision;
      correctionSchema = helios.correctionSchema;
      correctionSchemaName = "helios-circuit-correction";
      # Routes that may share one loaded Helios.
      maxStreams = 2;
      # Above the d9 service maximum measured on the three-slot shell (840 ns).
      latencyBoundNs = 2000;
      serviceRate = 1000000;
    };
  catalogs.v80-multislot = qshellTests.mkDecoderCatalog {
    name = "qshell-v80-multislot";
    inherit (multislot) shell;
    regions = 3;
    decoders = [
      {
        name = "helios-d3-circuit";
        contract = heliosContract 3 5 9;
        images = partialsOf "d3";
      }
      {
        name = "helios-d9-circuit";
        contract = heliosContract 9 47 228;
        images = partialsOf "d9";
      }
      {
        name = "loopback";
        contract = qshellTests.decoderContract {
          serviceName = "qshell-loopback";
          family = "loopback";
          codeFamily = "opaque_loopback";
          problemSizes = [ 1 ];
          decoderClass = "loopback";
          syndromeSchema = loopbackSchema;
          syndromeSchemaName = "opaque-loopback";
          correctionSchema = loopbackSchema;
          correctionSchemaName = "opaque-loopback";
          # Corrections echo the 64-byte requests of the test corpus.
          syndromeBytes = 64;
          correctionBytes = 64;
          maxStreams = 1;
          latencyBoundNs = 1000;
          serviceRate = 1000000;
          inherit sourceRevision;
        };
        images = partialsOf "loopback";
      }
    ];
  };

  hardwareTests = {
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
      applications = {
        d3 = application d3Sim (helios // { responseBound = 57; });
        d9 = application d9Sim (helios // { responseBound = 276; });
        loopback = application loopbackSim {
          syndromeSchema = loopbackSchema;
          correctionSchema = loopbackSchema;
          responseBound = 112;
        };
      };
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

    # qshelld on the three-slot shell: clients request decoders, share one,
    # are refused when the board is full, crash, and survive a restart of the
    # service; every decode through a handle is byte-exact.
    v80-decoder-service = qshellTests.mkHardwareTest {
      name = "v80-decoder-service";
      board = "v80";
      inherit drivers;
      images.multislot = {
        example = examples.v80-multislot;
        image = "shell";
        regions = 3;
      };
      applications = {
        d3 = application d3Sim (helios // { responseBound = 57; });
        d9 = application d9Sim (helios // { responseBound = 276; });
        loopback = application loopbackSim {
          syndromeSchema = loopbackSchema;
          correctionSchema = loopbackSchema;
          responseBound = 112;
        };
      };
      partials = [ ];
      steps = [
        {
          name = "decoder-service";
          image = "multislot";
          service = {
            catalog = catalogs.v80-multislot;
            actions =
              let
                d9 = {
                  family = "surface_code";
                  distance = 9;
                  decode = "d9";
                };
                d3 = {
                  family = "surface_code";
                  distance = 3;
                  decode = "d3";
                };
              in
              [
                { start = "fresh"; }
                (
                  d9
                  // {
                    request = "a";
                    expect.reconfigured = true;
                  }
                )
                (
                  d3
                  // {
                    request = "b";
                    expect.reconfigured = true;
                  }
                )
                # Helios allows two routes per loaded decoder.
                (
                  d9
                  // {
                    request = "c";
                    expect.sharesWith = "a";
                  }
                )
                {
                  request = "d";
                  family = "opaque_loopback";
                  distance = 1;
                  decode = "loopback";
                  expect.reconfigured = true;
                }
                # Every slot is busy and the route table is full.
                {
                  request = "e";
                  family = "surface_code";
                  distance = 3;
                  expect.refused = true;
                }
                { crash = "b"; }
                # The crashed client's slot is free again and keeps its d3.
                (
                  d3
                  // {
                    request = "f";
                    expect = {
                      reconfigured = false;
                      sameSlotAs = "b";
                    };
                  }
                )
                { release = "c"; }
                { stop = "kill"; }
                # The state file and the board agree: every slot keeps its decoder.
                { start = "restart"; }
                (
                  d9
                  // {
                    request = "g";
                    expect = {
                      reconfigured = false;
                      sameSlotAs = "a";
                    };
                  }
                )
                (
                  d9
                  // {
                    request = "h";
                    expect.sharesWith = "g";
                  }
                )
                # A third d9 route takes the slot of the idle loopback.
                (
                  d9
                  // {
                    request = "i";
                    expect.reconfigured = true;
                  }
                )
                { stop = "term"; }
                # A state file recorded for another shell is refused.
                { start = "foreign-state"; }
              ];
          };
        }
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
  inherit examples hardwareTests catalogs;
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
