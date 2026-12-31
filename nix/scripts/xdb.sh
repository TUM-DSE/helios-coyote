# xdb; its simulation commands use the board's simulator version.
for arg in "$@"; do
  if [ "$arg" = "sim" ]; then
    export COYOTE_NIX_XILINX_VERSION="$SIM_XILINX_VERSION"
    break
  fi
done
exec "$XDB" "$@"
