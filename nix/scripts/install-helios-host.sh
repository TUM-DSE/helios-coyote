# Usage: install-helios-host.sh <out> <rpath>
# Installs helios-host to <out>/libexec and the Coyote shared libraries of the
# build tree to <out>/lib, with every RPATH at <rpath>.
set -euo pipefail
out=$1 rpath=$2
mkdir -p "$out/lib" "$out/libexec"
install -m755 helios-host "$out/libexec/helios-host"
find . \( -type f -o -type l \) -path '*/coyote/*.so*' -exec cp -d {} "$out/lib/" \;
if [ -z "$(find "$out/lib" -name '*.so*' -print -quit)" ]; then
  echo "ERROR: no Coyote shared libraries were found under the build tree." >&2
  exit 1
fi
patchelf --set-rpath "$rpath" "$out/libexec/helios-host"
for so in "$out"/lib/*.so*; do
  if [ -f "$so" ] && [ ! -L "$so" ]; then
    patchelf --set-rpath "$rpath" "$so" || true
  fi
done
