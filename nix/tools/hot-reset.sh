host="$(uname -a)"
if [[ "$host" == *"rose"* ]]; then
  default_bdf="c1:00.0"
else
  default_bdf="e1:00.0"
fi
bdf="${1:-${COYOTE_BDF:-$default_bdf}}"

script_path="${HOT_RESET_SCRIPT:-}"
if [ -z "$script_path" ]; then
  if [ -f "$COYOTE_ROOT/sw/util/hot_reset.sh" ]; then
    script_path="$COYOTE_ROOT/sw/util/hot_reset.sh"
  elif [ -f "$COYOTE_ROOT/util/hot_reset.sh" ]; then
    script_path="$COYOTE_ROOT/util/hot_reset.sh"
  fi
fi

if [ -n "$script_path" ]; then
  if [ \! -f "$script_path" ]; then
    echo "ERROR: hot reset script not found: $script_path" >&2
    exit 1
  fi
  sudo bash "$script_path" "$bdf"
else
  echo "hot_reset.sh not found; using PCIe rescan fallback."
  echo 1 | sudo tee /sys/bus/pci/rescan >/dev/null
fi
