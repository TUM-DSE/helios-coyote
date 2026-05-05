host="$(hostname -s 2>/dev/null || hostname)"

if [ "$host" = "rose" ] && command -v xilinx-shell >/dev/null 2>&1; then
  if [ "${QCOS_IN_XILINX_SHELL:-0}" != "1" ]; then
    # `nix develop -c <cmd>` runs a non-interactive shell. Do not `exec`
    # into xilinx-shell there, or <cmd> will never run.
    if [[ $- == *i* ]]; then
      shell_cmd="$(getent passwd "$USER" 2>/dev/null | cut -d: -f7)"
      if [ -z "$shell_cmd" ]; then
        shell_cmd="${SHELL:-}"
      fi
      if [ -z "$shell_cmd" ]; then
        shell_name="$(ps -p $$ -o comm= 2>/dev/null || true)"
        shell_cmd="$(command -v "$shell_name" 2>/dev/null || true)"
      fi
      if [ -z "$shell_cmd" ]; then
        shell_cmd="$(command -v sh)"
      fi

      export QCOS_IN_XILINX_SHELL=1
      exec xilinx-shell -c "path_before=\"\$PATH\"; if [ -f /share/xilinx/Vivado/2023.2/settings64.sh ]; then source /share/xilinx/Vivado/2023.2/settings64.sh; fi; export PATH=\"\$path_before:\$PATH\"; hash -r 2>/dev/null || true; exec $shell_cmd"
    fi
  fi
fi


if ! command -v vivado >/dev/null 2>&1; then
  if [ -d /share/xilinx/Vivado/2023.2 ] && [ -d /share/xilinx/Vitis_HLS/2023.2 ]; then
    path_before="$PATH"

    export XILINX_VIVADO=/share/xilinx/Vivado/2023.2
    export XILINX_HLS=/share/xilinx/Vitis_HLS/2023.2
    export PATH=/share/xilinx/Vivado/2023.2/bin:/share/xilinx/Vitis_HLS/2023.2/bin:$PATH
    if [ -f /share/xilinx/Vivado/2023.2/settings64.sh ]; then
      # shellcheck source=/dev/null
      source /share/xilinx/Vivado/2023.2/settings64.sh
    fi

    export PATH="$path_before:$PATH"
    hash -r 2>/dev/null || true
  fi
fi

if ! check-xilinx-env >/dev/null 2>&1; then
  if ! { [ "$host" = "rose" ] && command -v xilinx-shell >/dev/null 2>&1; }; then
    echo "ERROR: cannot enter Xilinx env because required Xilinx tools are not available." >&2
    exit 1
  fi
fi
