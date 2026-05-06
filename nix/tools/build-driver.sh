platform="${TARGET_PLATFORM:-ultrascale_plus}"
flake_ref="$(resolve_flake_ref)"
package="$(resolve_driver_package_name "$platform")" || {
  echo "ERROR: unsupported TARGET_PLATFORM: $platform" >&2
  exit 1
}

out_path="$(nix build --print-out-paths "$flake_ref#$package")"
echo "Driver package: $out_path"
echo "Driver module: $out_path/coyote_driver.ko"
