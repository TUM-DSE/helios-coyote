project_root="$(resolve_project_root)"
platform="${TARGET_PLATFORM:-ultrascale_plus}"
driver_dir="$COYOTE_ROOT/driver"

if [[ "$COYOTE_ROOT" == /nix/store/* ]]; then
  driver_dir="$project_root/.build/driver-$platform"
  rm -rf "$driver_dir"
  mkdir -p "$driver_dir"
  cp -a "$COYOTE_ROOT/driver/." "$driver_dir/"
  chmod -R u+w "$driver_dir"
fi

cd "$driver_dir" || exit

kerneldir="$(resolve_kernel_build_dir)"
echo "Using KERNELDIR=$kerneldir"

make TARGET_PLATFORM="$platform" KERNELDIR="$kerneldir" -j "$(nproc)"
echo "Driver module: $driver_dir/build/coyote_driver.ko"
