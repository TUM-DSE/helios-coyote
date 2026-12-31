# The Helios decoder RTL: root pipeline and comparator, controller status
# reduction and correction serialization, full d9 decodes, graph elaboration
# and the synthesized d3 core.
q:
let
  inherit (q)
    lib
    mkHeliosHwSource
    mkHeliosQshellHwSource
    pkgs
    ;

  mkVerilatorCheck = import ./verilator.nix { inherit pkgs lib; };
  helios = import ./helios.nix { };
  tests = ../../hw/tests;
  tb = name: "${tests}/${name}.sv";

  # The standalone decoder of this tree and generated circuit-noise decoders.
  native = "${../../hw/src/hdl/helios}";
  circuit = d: "${mkHeliosHwSource d "circuit"}/src/hdl/helios";
  inherit (helios) design coreDirectories coreFiles;

  # A processing-unit root testbench against the decoder under `root`.
  rootBuild = root: flags: name: {
    top = name;
    inherit flags;
    includes = [ (design root "pe") ];
    files = [
      (design root "generics/tree_compare_solver.sv")
      (design root "pe/processing_unit_single_FPGA_v2.v")
      (tb name)
    ];
  };
  rootTestbenches = [
    "processing_unit_root_pipeline_tb"
    "processing_unit_root_chain_tb"
    "processing_unit_root_boundary_tb"
  ];
  # A testbench driving the whole decoder core under `root`.
  coreBuild = root: name: {
    top = name;
    includes = coreDirectories root;
    files = coreFiles root ++ [ (tb name) ];
  };
  controller = root: [
    (design root "generics/fifo_fwft.v")
    (design root "channels/serdes.sv")
    (design root "stage_controller/control_node_single_FPGA.v")
  ];
in
{
  circuit-correction-serialization-test = mkVerilatorCheck {
    name = "helios-circuit-correction-serialization-test";
    builds = [
      {
        top = "circuit_correction_serialization_tb";
        includes = [
          (design (circuit 9) "stage_controller")
          (design (circuit 9) "generics")
        ];
        files = [
          (design (circuit 9) "stage_controller/control_node_single_FPGA.v")
          (design (circuit 9) "channels/serdes.sv")
          (design (circuit 9) "generics/fifo_fwft.v")
          (tb "circuit_correction_serialization_tb")
        ];
      }
    ];
  };

  circuit-diagonal-graph-elaboration-test =
    pkgs.runCommand "helios-circuit-diagonal-graph-elaboration-test"
      { nativeBuildInputs = [ pkgs.verilator ]; }
      (
        lib.concatMapStrings
          (d: ''
            bash ${./graph-elaboration.sh} ${circuit d} ${lib.escapeShellArgs (helios.gridFlags d)}
          '')
          [
            3
            9
            13
          ]
        + "touch $out\n"
      );

  root-pipeline-test = mkVerilatorCheck {
    name = "helios-root-pipeline-test";
    builds =
      map (rootBuild native [ ]) rootTestbenches
      ++ map (rootBuild (circuit 9) [
        "-GNEIGHBOR_COUNT=12"
        "-GADDRESS_WIDTH=10"
      ]) rootTestbenches
      ++ [
        {
          top = "controller_root_convergence_tb";
          includes = [
            (design (circuit 9) "pe")
            (design (circuit 9) "stage_controller")
          ];
          files = [
            (design (circuit 9) "generics/tree_compare_solver.sv")
            (design (circuit 9) "generics/fifo_fwft.v")
            (design (circuit 9) "channels/serdes.sv")
            (design (circuit 9) "pe/processing_unit_single_FPGA_v2.v")
            (design (circuit 9) "stage_controller/control_node_single_FPGA.v")
            (tb "controller_root_convergence_tb")
          ];
        }
        # A functional gate, not a simulator-speed benchmark: the large
        # generated model is not optimized.
        (
          coreBuild (circuit 9) "circuit_d9_native_full_decode_tb"
          // {
            flags = [
              "-CFLAGS"
              "-O0"
            ];
            timeout = "90s";
          }
        )
      ];
  };

  circuit-d9-behavioral-gate-test = mkVerilatorCheck {
    name = "helios-circuit-d9-behavioral-gate-test";
    builds = [ (coreBuild (circuit 9) "circuit_d9_behavioral_gate_tb" // { timeout = "120s"; }) ];
  };

  controller-status-reduction-test = mkVerilatorCheck {
    name = "helios-controller-status-reduction-test";
    builds =
      map
        (d: {
          top = "controller_status_reduction_tb";
          flags = helios.gridFlags d;
          timeout = "60s";
          includes = [ (design (circuit d) "stage_controller") ];
          files = [
            (design (circuit d) "generics/plane_status_reducer.sv")
          ]
          ++ controller (circuit d)
          ++ [ (tb "controller_status_reduction_tb") ];
        })
        [
          9
          13
        ]
      ++
        map
          (d: {
            top = "Helios_single_FPGA";
            lint = true;
            flags = helios.gridFlags d;
            includes = [
              (design (circuit d) "pe")
              (design (circuit d) "stage_controller")
            ];
            files = coreFiles (circuit d);
          })
          [
            9
            13
          ];
  };

  minimum-root-comparator-test = mkVerilatorCheck {
    name = "helios-minimum-root-comparator-test";
    builds = [
      {
        top = "minimum_root_comparator_tb";
        flags = [ "-GCHANNEL_COUNT=6" ];
        files = [
          (design native "generics/tree_compare_solver.sv")
          (tb "minimum_root_comparator_tb")
        ];
      }
      {
        top = "minimum_root_comparator_tb";
        flags = [
          "-GCHANNEL_COUNT=12"
          "-GDATA_WIDTH=10"
        ];
        files = [
          (design (circuit 9) "generics/tree_compare_solver.sv")
          (tb "minimum_root_comparator_tb")
        ];
      }
    ];
  };

  # The packaged QShell d3 circuit controller's stage recurrence, and its
  # synthesized core without multiple drivers.
  qshell-circuit-d3-controller-structure-test =
    let
      root = "${mkHeliosQshellHwSource 3 "circuit"}/src/qshell/hdl";
    in
    mkVerilatorCheck {
      name = "helios-qshell-circuit-d3-controller-structure-test";
      builds = [
        {
          top = "circuit_d3_controller_stage_tb";
          includes = [
            (design root "channels")
            (design root "generics")
            (design root "stage_controller")
          ];
          files = controller root ++ [ (tb "circuit_d3_controller_stage_tb") ];
        }
      ];
      extraInputs = [ pkgs.yosys ];
      postCommands = "bash ${./synthesize-core.sh} ${root} $out\n";
    };
}
