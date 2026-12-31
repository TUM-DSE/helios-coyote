q:
let
  inherit (q)
    mkHeliosHwSource
    mkHeliosQshellHwSource
    mkHeliosQshellIntegratedHwSource
    pkgs
    qshell
    ;
  heliosQshellSourceContractCheck =
    let
      qshellSource = mkHeliosQshellHwSource 3 "phenom";
      integratedSource = mkHeliosQshellIntegratedHwSource 3 "phenom";
      standaloneSource = mkHeliosHwSource 3 "phenom";
    in
    pkgs.runCommand "helios-qshell-source-contract"
      {
        nativeBuildInputs = [
          pkgs.python3
          pkgs.verible
        ];
      }
      ''
        test -f ${qshellSource}/src/abi/hdl/qshell_abi_generated.svh
        grep -F 'QSHELL_ABI_VERSION = 2' \
          ${qshellSource}/src/abi/hdl/qshell_abi_generated.svh >/dev/null
        grep -F 'HELIOS_SCHEMA_PHENOM_SYNDROME'  \
          ${qshellSource}/src/qshell/hdl/helios_schema.svh >/dev/null
        grep -F 'HELIOS_SCHEMA_SPARSE_CORRECTION'  \
          ${qshellSource}/src/qshell/hdl/helios_schema.svh >/dev/null
        test -f ${qshellSource}/src/qshell/hdl/helios_qshell_wrapper.sv
        test -f ${qshellSource}/src/qshell/hdl/helios_qshell_request_capture.svh
        test -f ${qshellSource}/src/qshell/vfpga_top.svh
        test ! -e ${standaloneSource}/src/qshell
        test ! -e ${standaloneSource}/src/abi

        grep -F 'register_dynamic_service(' ${integratedSource}/CMakeLists.txt >/dev/null
        grep -F 'QSHELL_APPLICATION_SOURCE_DIRS' ${integratedSource}/CMakeLists.txt >/dev/null
        test ! -e ${integratedSource}/src/app/service
        test -f ${integratedSource}/src/app/helios/vfpga_top.svh
        test -f ${integratedSource}/src/app/helios/hdl/helios_qshell_wrapper.sv
        test -f ${integratedSource}/src/app/helios/hdl/helios_qshell_request_capture.svh
        test -f ${integratedSource}/src/app/helios/hdl/helios_coyote_wrapper.sv
        test -f ${integratedSource}/src/app/helios/hdl/qshell_abi_generated.svh
        test -f ${integratedSource}/src/app/helios/hdl/helios_schema.svh

        grep -F 'set(HELIOS_APP_SOURCES "src/qshell")' \
          ${qshellSource}/CMakeLists.txt >/dev/null
        test -f ${qshellSource}/src/qshell/hdl/helios_coyote_wrapper.sv
        test -f ${qshellSource}/src/qshell/hdl/helios_config.svh
        test -f ${qshellSource}/src/qshell/hdl/qshell_abi_generated.svh
        grep -F '`define HELIOS_CODE_DISTANCE 3' \
          ${qshellSource}/src/hdl/helios/helios_config.svh >/dev/null
        grep -F '`define HELIOS_NOISE_MODEL_PHENOM 1' \
          ${qshellSource}/src/hdl/helios/helios_config.svh >/dev/null

        verible-verilog-syntax \
          ${qshellSource}/src/hdl/helios/helios_coyote_wrapper.sv \
          ${qshellSource}/src/qshell/hdl/helios_qshell_wrapper.sv

        python3 - \
          ${qshellSource}/src/qshell/hdl/helios_qshell_wrapper.sv <<'PY'
        from pathlib import Path
        import sys

        rtl = Path(sys.argv[1]).read_text()
        synthesis_rtl = rtl.split("`ifndef SYNTHESIS", 1)[0]
        response_fsm = synthesis_rtl.split("case (state)", 1)[1].split("endcase", 1)[0]
        forbidden = (
            "helios_axis_out.t",
            "count_keep(",
            "native_response_capture_byte_count",
            "native_response_capture_malformed",
            "native_response_capture_over_bound",
            "native_response_capture_next_count",
        )
        for expression in forbidden:
            if expression in response_fsm:
                raise SystemExit(
                    f"wide native keep logic reached response FSM: {expression}"
                )
        for metadata in (
            "native_response_malformed_reg",
            "native_response_over_bound_reg",
        ):
            if metadata not in response_fsm:
                raise SystemExit(
                    f"response FSM does not consume registered metadata: {metadata}"
                )
        if "RESPONSE_ACCUM_W'(native_response_byte_count_reg)" not in synthesis_rtl:
            raise SystemExit("response count does not consume captured byte count")
        PY

        grep -F '#include <qshell/qshell_abi_generated.hpp>' \
          ${../../sw/include/helios/helios_qshell_protocol.h} >/dev/null
        if grep -R -n -E \
            'record_(header_bytes|abi_version) = [0-9]|constexpr.*magic\[' \
            ${../../sw/include} ${../../sw/src}; then
          echo "Helios contains a hand-written QSH2 ABI definition" >&2
          exit 1
        fi

        touch "$out"
      '';
in
{
  inherit
    heliosQshellSourceContractCheck
    ;
}
