if ! command -v vivado >/dev/null 2>&1; then
  if [ -d /share/xilinx/Vivado/2023.2 ] && [ -d /share/xilinx/Vitis_HLS/2023.2 ]; then
    export XILINX_VIVADO=/share/xilinx/Vivado/2023.2
    export XILINX_HLS=/share/xilinx/Vitis_HLS/2023.2
    export PATH=/share/xilinx/Vivado/2023.2/bin:/share/xilinx/Vitis_HLS/2023.2/bin:$PATH
    if [ -f /share/xilinx/Vivado/2023.2/settings64.sh ]; then
      # shellcheck source=/dev/null
      source /share/xilinx/Vivado/2023.2/settings64.sh
    fi
  fi
fi

if ! check-xilinx-env >/dev/null 2>&1; then
  echo "ERROR: cannot enter Xilinx env because Vivado is missing." >&2
  exit 1
fi
