export COYOTE_ROOT="@COYOTE_ROOT@"

project_root="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"

if [ -f "$project_root/sw/CMakeLists.txt" ] && [ "${QCOS_SKIP_AUTO_SW_CONFIGURE:-0}" != "1" ]; then
  sw_dir="$project_root/sw"
  build_dir="$sw_dir/.build"
  db_path="$build_dir/compile_commands.json"
  stamp_path="$build_dir/.qcos-config-fingerprint"
  preset="sw-default"

  if [ "${EN_SIM:-0}" = "1" ]; then
    preset="sw-sim"
  fi

  mkdir -p "$build_dir"

  cmake_version="$(cmake --version | head -n1)"
  arch="$(uname -m)"

  fingerprint="$({
    echo "preset=$preset"
    echo "cmake=$cmake_version"
    echo "arch=$arch"
    echo "en_sim=${EN_SIM:-0}"
    echo "extra_flags=${CMAKE_EXTRA_FLAGS:-}"
    echo "coyote_root=$COYOTE_ROOT"
    [ -f "$project_root/flake.lock" ] && sha256sum "$project_root/flake.lock"
    [ -f "$sw_dir/CMakeLists.txt" ] && sha256sum "$sw_dir/CMakeLists.txt"
    [ -f "$sw_dir/CMakePresets.json" ] && sha256sum "$sw_dir/CMakePresets.json"
  } | sha256sum | awk '{print $1}')"

  old_fingerprint=""
  if [ -f "$stamp_path" ]; then
    old_fingerprint="$(cat "$stamp_path")"
  fi

  if [ ! -f "$db_path" ] || [ "$fingerprint" != "$old_fingerprint" ]; then
    (
      cd "$sw_dir" || exit
      cmake --preset "$preset" -DCMAKE_POLICY_DEFAULT_CMP0167=OLD >/dev/null
    )
    printf '%s\n' "$fingerprint" > "$stamp_path"
  fi

  ln -sf "$db_path" "$project_root/compile_commands.json"
fi
