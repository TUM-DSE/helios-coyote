cd "$COYOTE_ROOT/driver" || exit

kerneldir="$(resolve_kernel_build_dir)"
echo "Using KERNELDIR=$kerneldir"

make TARGET_PLATFORM=ultrascale_plus KERNELDIR="$kerneldir" -j "$(nproc)"
echo "Driver module: $COYOTE_ROOT/driver/build/coyote_driver.ko"
