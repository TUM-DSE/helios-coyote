q:
let
  inherit (q)
    mkHeliosQshellHwSource
    pkgs
    qshellRevision
    ;
  heliosCoyoteWrapperTest =
    pkgs.runCommand "helios-coyote-wrapper-test"
      {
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
          --top-module helios_coyote_wrapper_tb \
          --Mdir build \
          -I${../../hw/src/hdl/helios} \
          ${../../hw/tests/helios_coyote_wrapper_tb.sv}
        timeout 30s ./build/Vhelios_coyote_wrapper_tb
        touch "$out"
      '';

  heliosQshellWrapperTest =
    let
      qshellSource = mkHeliosQshellHwSource 3 "phenom";
      circuitD9QshellSource = mkHeliosQshellHwSource 9 "circuit";
      circuitD13QshellSource = mkHeliosQshellHwSource 13 "circuit";
    in
    pkgs.runCommand "helios-qshell-wrapper-test"
      {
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
          -DHELIOS_NATIVE_BYTE_IO \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module tb \
          --Mdir build \
          -I${qshellSource}/src/abi/hdl \
          -I${qshellSource}/src/qshell/hdl \
          ${../../hw/tests/helios_qshell_wrapper_tb.sv}
        timeout 30s ./build/Vtb

        mkdir -p build-circuit
        verilator \
          -DHELIOS_NATIVE_BYTE_IO \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module tb \
          --Mdir build-circuit \
          -I${circuitD13QshellSource}/src/abi/hdl \
          -I${circuitD13QshellSource}/src/qshell/hdl \
          ${../../hw/tests/helios_qshell_wrapper_tb.sv}
        timeout 30s ./build-circuit/Vtb

        mkdir -p build-registered-d9
        verilator \
          -DHELIOS_NATIVE_BYTE_IO \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GCODE_DISTANCE=9 \
          --top-module helios_qshell_registered_boundaries_tb \
          --Mdir build-registered-d9 \
          -I${circuitD9QshellSource}/src/abi/hdl \
          -I${circuitD9QshellSource}/src/qshell/hdl \
          ${../../hw/tests/helios_qshell_registered_boundaries_tb.sv}
        timeout 30s \
          ./build-registered-d9/Vhelios_qshell_registered_boundaries_tb

        mkdir -p build-registered-d13
        verilator \
          -DHELIOS_NATIVE_BYTE_IO \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          -GCODE_DISTANCE=13 \
          --top-module helios_qshell_registered_boundaries_tb \
          --Mdir build-registered-d13 \
          -I${circuitD13QshellSource}/src/abi/hdl \
          -I${circuitD13QshellSource}/src/qshell/hdl \
          ${../../hw/tests/helios_qshell_registered_boundaries_tb.sv}
        timeout 30s \
          ./build-registered-d13/Vhelios_qshell_registered_boundaries_tb

        mkdir -p build-response-buffer
        verilator \
          -DHELIOS_NATIVE_BYTE_IO \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module helios_qshell_response_buffer_tb \
          --Mdir build-response-buffer \
          -I${circuitD13QshellSource}/src/abi/hdl \
          -I${circuitD13QshellSource}/src/qshell/hdl \
          ${../../hw/tests/helios_qshell_response_buffer_tb.sv}
        timeout 30s \
          ./build-response-buffer/Vhelios_qshell_response_buffer_tb
        touch "$out"
      '';

  heliosQshellNativeApplicationTest =
    let
      applicationSource = mkHeliosQshellHwSource 3 "circuit";
    in
    pkgs.runCommand "helios-qshell-native-application"
      {
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        set -euo pipefail
        helios_root=${applicationSource}/src/qshell/hdl
        abi_root=${applicationSource}/src/abi/hdl
        sources=(
          "$helios_root/design/channels/neighbor_link_internal_v2.v"
          "$helios_root/design/generics/plane_status_reducer.sv"
          "$helios_root/design/generics/tree_compare_solver.sv"
          "$helios_root/design/generics/fifo_fwft.v"
          "$helios_root/design/channels/serdes.sv"
          "$helios_root/design/pe/processing_unit_single_FPGA_v2.v"
          "$helios_root/design/stage_controller/control_node_single_FPGA.v"
          "$helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv"
          "$helios_root/design/wrappers/Helios_single_FPGA_core.v"
          "$helios_root/helios_coyote_wrapper.sv"
          "$helios_root/helios_native_wide_core.sv"
          "$helios_root/helios_qshell_streaming_adapter.sv"
          ${../../hw/tests/helios_qshell_native_d3_oracle_tb.sv}
        )
        common_args=(
          --binary --timing --assert --build-jobs 8 -Wno-fatal
          --top-module helios_qshell_native_d3_oracle_tb
          -I"$abi_root" -I"$helios_root"
          -I"$helios_root/design/channels"
          -I"$helios_root/design/generics"
          -I"$helios_root/design/pe"
          -I"$helios_root/design/stage_controller"
          -I"$helios_root/design/wrappers"
        )
        mkdir -p build/native build/serial "$out/oracle-fixtures"
        verilator "''${common_args[@]}" --Mdir build/native "''${sources[@]}"
        timeout 30s build/native/Vhelios_qshell_native_d3_oracle_tb \
          +count=8 +output=build/native-smoke.tsv
        timeout 900s build/native/Vhelios_qshell_native_d3_oracle_tb \
          +output="$out/oracle-fixtures/native-wide.tsv"
        verilator -DHELIOS_NATIVE_BYTE_IO "''${common_args[@]}" \
          --Mdir build/serial "''${sources[@]}"
        timeout 1800s build/serial/Vhelios_qshell_native_d3_oracle_tb \
          +output="$out/oracle-fixtures/byte-serial.tsv"
        python3 ${../../scripts/compare_d3_native_oracle.py} \
          "$out/oracle-fixtures/native-wide.tsv" \
          "$out/oracle-fixtures/byte-serial.tsv" \
          "$out/oracle-fixtures/comparison.txt"
        cp ${applicationSource}/src/qshell/hdl/helios_config.svh \
          "$out/oracle-fixtures/helios_config.svh"
        cp ${applicationSource}/src/abi/hdl/qshell_abi_generated.svh \
          "$out/oracle-fixtures/qshell_abi_generated.svh"
        {
          echo 'native application fixture: helios_qshell_wrapper (d3 circuit)'
          echo 'Helios source state is identified by the following generated-source manifest and local test/flake hashes'
          echo 'QShell pinned source revision or path-source NAR hash: ${qshellRevision}'
          echo 'geometry: GRID_WIDTH_X=4 GRID_WIDTH_Z=1 GRID_WIDTH_U=3; 12 syndrome bits'
          echo 'wire protocol: one-beat QSH2 ABI-2; request keep=53 low lanes/TLAST=1, response keep=57 low lanes/TLAST=1'
          echo 'payload sizes: request=5 native bytes, response=9 bytes'
          echo 'native payload: 0x01, 0x02, then low nibbles syndrome[3:0], [7:4], [11:8] in rounds0..2; each high nibble is zero'
          echo 'response layout: iteration byte, big-endian 16-bit decoder cycle counter, three 2-byte corrections'
          echo 'QSH2 response record_sequence is zeroed by the application adapter; endpoint IDs are swapped'
          echo 'commands: Verilator --binary --timing --assert; 4096 exhaustive patterns per frontend'
          verilator --version
          python3 --version
          echo 'generated source tree SHA256 manifest follows'
          find "$helios_root" "$abi_root" -type f -print0 | sort -z | xargs -0 sha256sum
          sha256sum ${../../hw/tests/helios_qshell_native_d3_oracle_tb.sv} ${../../scripts/compare_d3_native_oracle.py} ${../../flake.nix}
        } > "$out/oracle-fixtures/provenance.txt"
        sha256sum "$out"/oracle-fixtures/* > "$out/oracle-fixtures/SHA256SUMS"
        touch "$out"
      '';

  heliosQshellRealD9BehaviorTest =
    let
      circuitD9QshellSource = mkHeliosQshellHwSource 9 "circuit";
    in
    pkgs.runCommand "helios-qshell-real-d9-behavior-test"
      {
        nativeBuildInputs = [
          pkgs.gnumake
          pkgs.python3
          pkgs.stdenv.cc
          pkgs.verilator
        ];
      }
      ''
        helios_root=${circuitD9QshellSource}/src/qshell/hdl
        verilator \
          --binary \
          --timing \
          --assert \
          --build-jobs 8 \
          -Wno-fatal \
          --top-module helios_qshell_real_d9_behavior_tb \
          --Mdir build-qsh-real-d9 \
          -I$helios_root \
          -I$helios_root/design/channels \
          -I$helios_root/design/generics \
          -I$helios_root/design/pe \
          -I$helios_root/design/stage_controller \
          -I$helios_root/design/wrappers \
          $helios_root/design/channels/neighbor_link_internal_v2.v \
          $helios_root/design/generics/plane_status_reducer.sv \
          $helios_root/design/generics/tree_compare_solver.sv \
          $helios_root/design/generics/fifo_fwft.v \
          $helios_root/design/channels/serdes.sv \
          $helios_root/design/pe/processing_unit_single_FPGA_v2.v \
          $helios_root/design/stage_controller/control_node_single_FPGA.v \
          $helios_root/design/wrappers/single_FPGA_decoding_graph_dynamic_rsc.sv \
          $helios_root/design/wrappers/Helios_single_FPGA_core.v \
          $helios_root/helios_coyote_wrapper.sv \
          ${../..}/hw/tests/helios_qshell_real_d9_behavior_tb.sv
        timeout 150s ./build-qsh-real-d9/Vhelios_qshell_real_d9_behavior_tb
        touch "$out"
      '';

  heliosQshellRequestCaptureTest =
    let
      circuitD13QshellSource = mkHeliosQshellHwSource 13 "circuit";
    in
    pkgs.runCommand "helios-qshell-request-capture-test"
      {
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
          -DHELIOS_NATIVE_BYTE_IO \
          --binary \
          --timing \
          --assert \
          -Wno-fatal \
          --top-module helios_qshell_request_capture_tb \
          --Mdir build \
          -I${circuitD13QshellSource}/src/abi/hdl \
          -I${circuitD13QshellSource}/src/qshell/hdl \
          ${../../hw/tests/helios_qshell_request_capture_tb.sv}
        timeout 30s ./build/Vhelios_qshell_request_capture_tb
        touch "$out"
      '';

  heliosQshellRequestCaptureStructureTest =
    let
      captureSource = ../../hw/src/qshell/hdl/helios_qshell_request_capture.svh;
      wrapperSource = ../../hw/src/qshell/hdl/helios_qshell_wrapper.sv;
    in
    pkgs.runCommand "helios-qshell-request-capture-structure-test"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.yosys
        ];
      }
      ''
        generate_netlist() {
          local label="$1"
          local buffer_beats="$2"
          local beat_index_width="$3"

          cat > "$label.ys" <<EOF
        read_verilog -sv -DSYNTHESIS ${captureSource}
        chparam -set DATA_W 512 -set KEEP_W 64 -set ID_W 6 -set BUFFER_BEATS $buffer_beats -set BEAT_INDEX_W $beat_index_width helios_qshell_request_capture
        hierarchy -check -top helios_qshell_request_capture
        proc
        opt
        check -assert
        write_json $label.json
        EOF
          yosys -ql "$label.log" "$label.ys"

          python3 ${../../hw/tests/check_qshell_request_capture.py} \
            --netlist "$label.json" \
            --capture-source ${captureSource} \
            --wrapper-source ${wrapperSource} \
            --data-width 512 \
            --buffer-beats "$buffer_beats"
        }

        generate_netlist distance-9 2 1
        generate_netlist maximum 4 2

        mkdir -p "$out"
        cp distance-9.json distance-9.log maximum.json maximum.log "$out/"
      '';
in
{
  inherit
    heliosCoyoteWrapperTest
    heliosQshellWrapperTest
    heliosQshellNativeApplicationTest
    heliosQshellRealD9BehaviorTest
    heliosQshellRequestCaptureTest
    heliosQshellRequestCaptureStructureTest
    ;
}
