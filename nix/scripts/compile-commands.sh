# Sourced by the development shells: configures the host build (sw/) in a
# cache directory and links its compile_commands.json into the repository.
# HELIOS_SKIP_AUTO_COMPILE_COMMANDS=1 skips it; HELIOS_SW_CMAKE_PRESET selects
# the preset (sw-default, or sw-sim with EN_SIM=1).
if [ "${HELIOS_SKIP_AUTO_COMPILE_COMMANDS:-0}" != "1" ]; then
  helios_project_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
  helios_sw_dir="$helios_project_root/sw"

  if [ -f "$helios_sw_dir/CMakeLists.txt" ]; then
    helios_project_id="$(printf '%s' "$helios_project_root" | sha256sum | awk '{print substr($1, 1, 16)}')"
    helios_cache_home="${XDG_CACHE_HOME:-${HOME:-/tmp}/.cache}"
    helios_compile_root="${HELIOS_COMPILE_COMMANDS_ROOT:-$helios_cache_home/helios-coyote/$helios_project_id}"
    helios_build_dir="$helios_compile_root/sw"
    helios_log_path="$helios_build_dir/cmake-configure.log"
    helios_preset="${HELIOS_SW_CMAKE_PRESET:-sw-default}"

    if [ "${EN_SIM:-0}" = "1" ]; then
      helios_preset="${HELIOS_SW_CMAKE_PRESET:-sw-sim}"
    fi

    mkdir -p "$helios_build_dir"

    if ! cmake -S "$helios_sw_dir" --preset "$helios_preset" -B "$helios_build_dir" >"$helios_log_path" 2>&1; then
      echo "helios-coyote: CMake configure failed; see $helios_log_path" >&2
      tail -n 40 "$helios_log_path" >&2 || true
      exit 1
    fi

    if [ -f "$helios_build_dir/compile_commands.json" ]; then
      ln -sfn "$helios_build_dir/compile_commands.json" "$helios_project_root/compile_commands.json"
    fi
  fi
fi
