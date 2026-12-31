q:
let
  inherit (q)
    heliosQshellWrapperTest
    mkHeliosHwSource
    mkHeliosQshellHwSource
    pkgs
    ;
  heliosCircuitCorrectionSerializationTest =
    let
      circuitSource = mkHeliosHwSource 9 "circuit";
    in
    pkgs.runCommand "helios-circuit-correction-serialization-test"
      {
        nativeBuildInputs = [
          pkgs.verilator
          pkgs.stdenv.cc
          pkgs.python3
        ];
      }
      ''
        helios_root=${circuitSource}/src/hdl/helios
        verilator --binary --timing -Wno-fatal --top-module circuit_correction_serialization_tb --Mdir build-correction-serialization -I$helios_root/design/stage_controller -I$helios_root/design/generics $helios_root/design/stage_controller/control_node_single_FPGA.v $helios_root/design/channels/serdes.sv $helios_root/design/generics/fifo_fwft.v ${../../hw/tests/circuit_correction_serialization_tb.sv}
        timeout 30s ./build-correction-serialization/Vcircuit_correction_serialization_tb
        touch $out
      '';

  heliosCircuitDiagonalGraphElaborationTest =
    let
      circuitD3Source = mkHeliosHwSource 3 "circuit";
      circuitD9Source = mkHeliosHwSource 9 "circuit";
      circuitD13Source = mkHeliosHwSource 13 "circuit";
    in
    pkgs.runCommand "helios-circuit-diagonal-graph-elaboration-test"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.verilator
        ];
      }
      ''
        check_graph() {
          local label="$1"
          local source_root="$2"
          local grid_width_x="$3"
          local grid_width_z="$4"
          local grid_width_u="$5"
          local helios_root="$source_root/src/hdl/helios"
          local log="verilator-$label.log"

          if ! verilator \
            --lint-only \
            -Wno-fatal \
            --top-module single_FPGA_decoding_graph_dynamic_rsc \
            --Mdir "build-$label" \
            "-GGRID_WIDTH_X=$grid_width_x" \
            "-GGRID_WIDTH_Z=$grid_width_z" \
            "-GGRID_WIDTH_U=$grid_width_u" \
            "-I$helios_root/design/channels" \
            "-I$helios_root/design/generics" \
            "-I$helios_root/design/pe" \
            "-I$helios_root/design/wrappers" \
            "$helios_root/design/channels/neighbor_link_internal_v2.v" \
            "$helios_root/design/generics/plane_status_reducer.sv" \
            "$helios_root/design/generics/tree_compare_solver.sv" \
            "$helios_root/design/pe/processing_unit_single_FPGA_v2.v" \
            "$helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv" \
            >"$log" 2>&1; then
            cat "$log" >&2
            return 1
          fi

          if grep -E \
            "%Warning-MULTIDRIVEN: .*\\.neighbor_(fully_grown|is_boundary)" \
            "$log" >/dev/null; then
            echo "$label has a multiply driven PE neighbor direction" >&2
            cat "$log" >&2
            return 1
          fi
        }

        check_graph d3 ${circuitD3Source} 4 1 3
        python3 ${../../hw/tests/check_circuit_diag_hook_unique.py} \
          --label d3 --grid-width-x 4 --grid-width-z 1 --grid-width-u 3
        check_graph d9 ${circuitD9Source} 10 4 9
        python3 ${../../hw/tests/check_circuit_diag_hook_unique.py} \
          --label d9 --grid-width-x 10 --grid-width-z 4 --grid-width-u 9
        check_graph d13 ${circuitD13Source} 14 6 13
        python3 ${../../hw/tests/check_circuit_diag_hook_unique.py} \
          --label d13 --grid-width-x 14 --grid-width-z 6 --grid-width-u 13

        mkdir -p "$out"
        printf '%s\n' 'd3 X=4 Z=1 U=3' 'd9 X=10 Z=4 U=9' 'd13 X=14 Z=6 U=13' \
          > "$out/elaborated-parameters"
      '';

  heliosRootPipelineTest =
    pkgs.runCommand "helios-root-pipeline-test"
      {
        circuitSource = mkHeliosHwSource 9 "circuit";
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        mkdir -p build
        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module processing_unit_root_pipeline_tb \
          --Mdir build \
          -I${../..}/hw/src/hdl/helios/design/pe \
          ${../..}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
          ${../..}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          ${../..}/hw/tests/processing_unit_root_pipeline_tb.sv
        timeout 30s ./build/Vprocessing_unit_root_pipeline_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module processing_unit_root_chain_tb \
          --Mdir build-chain \
          -I${../..}/hw/src/hdl/helios/design/pe \
          ${../..}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
          ${../..}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          ${../..}/hw/tests/processing_unit_root_chain_tb.sv
        timeout 30s ./build-chain/Vprocessing_unit_root_chain_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module processing_unit_root_boundary_tb \
          --Mdir build-boundary \
          -I${../..}/hw/src/hdl/helios/design/pe \
          ${../..}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
          ${../..}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          ${../..}/hw/tests/processing_unit_root_boundary_tb.sv
        timeout 30s ./build-boundary/Vprocessing_unit_root_boundary_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GNEIGHBOR_COUNT=12 \
          -GADDRESS_WIDTH=10 \
          --top-module processing_unit_root_pipeline_tb \
          --Mdir build-circuit \
          -I$circuitSource/src/hdl/helios/design/pe \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          ${../..}/hw/tests/processing_unit_root_pipeline_tb.sv
        timeout 30s ./build-circuit/Vprocessing_unit_root_pipeline_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GNEIGHBOR_COUNT=12 \
          -GADDRESS_WIDTH=10 \
          --top-module processing_unit_root_chain_tb \
          --Mdir build-circuit-chain \
          -I$circuitSource/src/hdl/helios/design/pe \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          ${../..}/hw/tests/processing_unit_root_chain_tb.sv
        timeout 30s ./build-circuit-chain/Vprocessing_unit_root_chain_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GNEIGHBOR_COUNT=12 \
          -GADDRESS_WIDTH=10 \
          --top-module processing_unit_root_boundary_tb \
          --Mdir build-circuit-boundary \
          -I$circuitSource/src/hdl/helios/design/pe \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          ${../..}/hw/tests/processing_unit_root_boundary_tb.sv
        timeout 30s \
          ./build-circuit-boundary/Vprocessing_unit_root_boundary_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module controller_root_convergence_tb \
          --Mdir build-controller-convergence \
          -I$circuitSource/src/hdl/helios/design/pe \
          -I$circuitSource/src/hdl/helios/design/stage_controller \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          $circuitSource/src/hdl/helios/design/generics/fifo_fwft.v \
          $circuitSource/src/hdl/helios/design/channels/serdes.sv \
          $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          $circuitSource/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v \
          ${../..}/hw/tests/controller_root_convergence_tb.sv
        timeout 30s ./build-controller-convergence/Vcontroller_root_convergence_tb

        # This is a functional gate, not a simulator-speed benchmark.
        # Avoid optimizing the large generated C++ model on every rebuild.
        verilator \
          --binary \
          --timing \
          --assert \
          --build-jobs 8 \
          -CFLAGS "-O0" \
          -Wno-fatal \
          --top-module circuit_d9_native_full_decode_tb \
          --Mdir build-circuit-d9-native \
          -I$circuitSource/src/hdl/helios/design/channels \
          -I$circuitSource/src/hdl/helios/design/generics \
          -I$circuitSource/src/hdl/helios/design/pe \
          -I$circuitSource/src/hdl/helios/design/stage_controller \
          -I$circuitSource/src/hdl/helios/design/wrappers \
          $circuitSource/src/hdl/helios/design/channels/neighbor_link_internal_v2.v \
          $circuitSource/src/hdl/helios/design/generics/plane_status_reducer.sv \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          $circuitSource/src/hdl/helios/design/generics/fifo_fwft.v \
          $circuitSource/src/hdl/helios/design/channels/serdes.sv \
          $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          $circuitSource/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v \
          $circuitSource/src/hdl/helios/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
          $circuitSource/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v \
          ${../..}/hw/tests/circuit_d9_native_full_decode_tb.sv
        timeout 90s ./build-circuit-d9-native/Vcircuit_d9_native_full_decode_tb
        touch "$out"
      '';

  heliosCircuitD9BehavioralGateTest =
    pkgs.runCommand "helios-circuit-d9-behavioral-gate-test"
      {
        circuitSource = mkHeliosHwSource 9 "circuit";
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        verilator \
          --binary \
          --timing \
          --assert \
          --build-jobs 8 \
          -Wno-fatal \
          --top-module circuit_d9_behavioral_gate_tb \
          --Mdir build-circuit-d9-behavioral-gate \
          -I$circuitSource/src/hdl/helios/design/channels \
          -I$circuitSource/src/hdl/helios/design/generics \
          -I$circuitSource/src/hdl/helios/design/pe \
          -I$circuitSource/src/hdl/helios/design/stage_controller \
          -I$circuitSource/src/hdl/helios/design/wrappers \
          $circuitSource/src/hdl/helios/design/channels/neighbor_link_internal_v2.v \
          $circuitSource/src/hdl/helios/design/generics/plane_status_reducer.sv \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          $circuitSource/src/hdl/helios/design/generics/fifo_fwft.v \
          $circuitSource/src/hdl/helios/design/channels/serdes.sv \
          $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          $circuitSource/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v \
          $circuitSource/src/hdl/helios/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
          $circuitSource/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v \
          ${../..}/hw/tests/circuit_d9_behavioral_gate_tb.sv
        timeout 120s ./build-circuit-d9-behavioral-gate/Vcircuit_d9_behavioral_gate_tb
        touch "$out"
      '';

  heliosControllerStatusReductionTest =
    let
      circuitD9Source = mkHeliosHwSource 9 "circuit";
      circuitD13Source = mkHeliosHwSource 13 "circuit";
    in
    pkgs.runCommand "helios-controller-status-reduction-test"
      {
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        run_status_test() {
          source_dir="$1"
          build_dir="$2"
          grid_x="$3"
          grid_z="$4"
          grid_u="$5"

          verilator \
            --binary \
            --timing \
            --assert \
            -Wno-fatal \
            --top-module controller_status_reduction_tb \
            --Mdir "$build_dir" \
            -GGRID_WIDTH_X="$grid_x" \
            -GGRID_WIDTH_Z="$grid_z" \
            -GGRID_WIDTH_U="$grid_u" \
            -I"$source_dir/src/hdl/helios/design/stage_controller" \
            "$source_dir/src/hdl/helios/design/generics/plane_status_reducer.sv" \
            "$source_dir/src/hdl/helios/design/generics/fifo_fwft.v" \
            "$source_dir/src/hdl/helios/design/channels/serdes.sv" \
            "$source_dir/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v" \
            ${../..}/hw/tests/controller_status_reduction_tb.sv
          timeout 60s "./$build_dir/Vcontroller_status_reduction_tb"
        }

        lint_core() {
          source_dir="$1"
          grid_x="$2"
          grid_z="$3"
          grid_u="$4"

          verilator \
            --lint-only \
            -Wno-fatal \
            --top-module Helios_single_FPGA \
            -GGRID_WIDTH_X="$grid_x" \
            -GGRID_WIDTH_Z="$grid_z" \
            -GGRID_WIDTH_U="$grid_u" \
            -I"$source_dir/src/hdl/helios/design/pe" \
            -I"$source_dir/src/hdl/helios/design/stage_controller" \
            "$source_dir/src/hdl/helios/design/generics/plane_status_reducer.sv" \
            "$source_dir/src/hdl/helios/design/generics/tree_compare_solver.sv" \
            "$source_dir/src/hdl/helios/design/generics/fifo_fwft.v" \
            "$source_dir/src/hdl/helios/design/channels/serdes.sv" \
            "$source_dir/src/hdl/helios/design/channels/neighbor_link_internal_v2.v" \
            "$source_dir/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v" \
            "$source_dir/src/hdl/helios/design/stage_controller/control_node_single_FPGA.v" \
            "$source_dir/src/hdl/helios/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv" \
            "$source_dir/src/hdl/helios/design/wrappers/Helios_single_FPGA_core.v"
        }

        run_status_test ${circuitD9Source} build-d9 10 4 9
        run_status_test ${circuitD13Source} build-d13 14 6 13
        lint_core ${circuitD9Source} 10 4 9
        lint_core ${circuitD13Source} 14 6 13
        touch "$out"
      '';

  heliosMinimumRootComparatorTest =
    pkgs.runCommand "helios-minimum-root-comparator-test"
      {
        circuitSource = mkHeliosHwSource 9 "circuit";
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GCHANNEL_COUNT=6 \
          --top-module minimum_root_comparator_tb \
          --Mdir build-native \
          ${../..}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
          ${../..}/hw/tests/minimum_root_comparator_tb.sv
        timeout 30s ./build-native/Vminimum_root_comparator_tb

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GCHANNEL_COUNT=12 \
          -GDATA_WIDTH=10 \
          --top-module minimum_root_comparator_tb \
          --Mdir build-circuit \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          ${../..}/hw/tests/minimum_root_comparator_tb.sv
        timeout 30s ./build-circuit/Vminimum_root_comparator_tb
        touch "$out"
      '';

  heliosRootComparatorRegisterStructureTest =
    pkgs.runCommand "helios-root-comparator-register-structure-test"
      {
        circuitSource = mkHeliosHwSource 9 "circuit";
        nativeBuildInputs = [
          pkgs.python3
          pkgs.yosys
        ];
      }
      ''
        generate_netlist() {
          local label="$1"
          local source_file="$2"
          local data_width="$3"
          local channel_count="$4"
          local index_width="$5"

          cat > "$label.ys" <<EOF
        read_verilog -sv $source_file
        chparam -set DATA_WIDTH $data_width -set CHANNEL_COUNT $channel_count -set INDEX_WIDTH $index_width min_val_less_8x_with_index
        hierarchy -top min_val_less_8x_with_index
        proc
        write_json $label.json
        EOF
          yosys -ql "$label.log" "$label.ys"
        }

        generate_netlist \
          normal \
          ${../..}/hw/src/hdl/helios/design/generics/tree_compare_solver.sv \
          6 6 3
        generate_netlist \
          circuit \
          $circuitSource/src/hdl/helios/design/generics/tree_compare_solver.sv \
          10 12 4

        python3 ${../..}/hw/tests/check_root_comparator_registers.py \
          --netlist "normal:$PWD/normal.json:6:6" \
          --netlist "circuit:$PWD/circuit.json:10:12" \
          --processing-unit \
            ${../..}/hw/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v \
          --processing-unit \
            $circuitSource/src/hdl/helios/design/pe/processing_unit_single_FPGA_v2.v

        mkdir -p "$out"
        cp normal.json normal.log circuit.json circuit.log "$out/"
      '';

  heliosQshellCircuitD3ControllerStructureTest =
    let
      circuitQshellSource = mkHeliosQshellHwSource 3 "circuit";
    in
    pkgs.runCommand "helios-qshell-circuit-d3-controller-structure-test"
      {
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
          pkgs.yosys
        ];
      }
      ''
        helios_root=${circuitQshellSource}/src/qshell/hdl
        controller="$helios_root/design/stage_controller/control_node_single_FPGA.v"
        core="$helios_root/design/wrappers/Helios_single_FPGA_core.v"

        grep -F '`define HELIOS_GRID_WIDTH_X 4' "$helios_root/helios_config.svh" >/dev/null
        grep -F '`define HELIOS_GRID_WIDTH_Z 1' "$helios_root/helios_config.svh" >/dev/null
        grep -F '`define HELIOS_GRID_WIDTH_U 3' "$helios_root/helios_config.svh" >/dev/null
        grep -F '`define HELIOS_NOISE_MODEL_CIRCUIT 1' "$helios_root/helios_config.svh" >/dev/null

        if grep -n -w previous_global_stage "$controller" "$core"; then
          echo "circuit controller exposes an unused stage-history output" >&2
          exit 1
        fi

        verilator \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module circuit_d3_controller_stage_tb \
          --Mdir build-controller \
          -I"$helios_root/design/channels" \
          -I"$helios_root/design/generics" \
          -I"$helios_root/design/stage_controller" \
          "$helios_root/design/generics/fifo_fwft.v" \
          "$helios_root/design/channels/serdes.sv" \
          "$controller" \
          ${../../hw/tests/circuit_d3_controller_stage_tb.sv}
        timeout 30s ./build-controller/Vcircuit_d3_controller_stage_tb

        cat > synth.ys <<EOF
        read_verilog -sv \
          -I$helios_root/design/channels \
          -I$helios_root/design/generics \
          -I$helios_root/design/pe \
          -I$helios_root/design/stage_controller \
          -I$helios_root/design/wrappers \
          $helios_root/design/channels/neighbor_link_internal_v2.v \
          $helios_root/design/generics/fifo_fwft.v \
          $helios_root/design/generics/plane_status_reducer.sv \
          $helios_root/design/generics/tree_compare_solver.sv \
          $helios_root/design/channels/serdes.sv \
          $helios_root/design/pe/processing_unit_single_FPGA_v2.v \
          $controller \
          $helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
          $core
        hierarchy -check -top Helios_single_FPGA
        synth -top Helios_single_FPGA -flatten
        check -assert
        write_json synthesized-core.json
        EOF
        yosys -ql synth.log synth.ys

        if grep -E -i 'multiple conflicting drivers|multiple drivers|UNCONN_OUT' \
            synth.log synthesized-core.json; then
          echo "packaged circuit-d3 core contains a multiple-driver structure" >&2
          exit 1
        fi
        grep -F 'global_stage_previous' synthesized-core.json >/dev/null

        # These public checks retain the surrounding recurrence,
        # convergence/tie, QSH2 framing/backpressure, and beat-II-one
        # contracts while this check targets the synthesized d3 core.
        test -e ${heliosRootPipelineTest}
        test -e ${heliosMinimumRootComparatorTest}
        test -e ${heliosControllerStatusReductionTest}
        test -e ${heliosQshellWrapperTest}

        mkdir -p "$out"
        cp synth.log synthesized-core.json "$out/"
        printf '%s\n' \
          'packaged QShell circuit d3: X=4 Z=1 U=3' \
          'controller stage history: internal one-cycle recurrence' \
          'synthesis structure: no dead output or multiple driver' \
          'framing/backpressure/input beat II: preserved' \
          > "$out/contract"
      '';
in
{
  inherit
    heliosCircuitCorrectionSerializationTest
    heliosCircuitDiagonalGraphElaborationTest
    heliosRootPipelineTest
    heliosCircuitD9BehavioralGateTest
    heliosControllerStatusReductionTest
    heliosMinimumRootComparatorTest
    heliosRootComparatorRegisterStructureTest
    heliosQshellCircuitD3ControllerStructureTest
    ;
}
