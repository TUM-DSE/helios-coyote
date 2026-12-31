q:
let
  inherit (q)
    hostCoyoteRoot
    isX86_64
    lib
    linuxSystems
    pkgs
    qshell
    ;
  heliosHost = pkgs.stdenv.mkDerivation {
    pname = "helios-coyote-host";
    version = "0.1.0";
    src = ../sw;

    nativeBuildInputs = with pkgs; [
      cmake
      gnumake
      pkg-config
      python3
      patchelf
    ];
    buildInputs = with pkgs; [ boost ];

    COYOTE_ROOT = hostCoyoteRoot;
    QSHELL_ROOT = qshell;
    cmakeFlags = [
      "-DCMAKE_POLICY_VERSION_MINIMUM=3.10"
      "-DCMAKE_POLICY_DEFAULT_CMP0167=OLD"
    ]
    ++ lib.optionals (!isX86_64) [ "-DEN_AVX=0" ];

    doCheck = true;
    checkPhase = ''
      runHook preCheck
      ctest --output-on-failure
      runHook postCheck
    '';

    installPhase = ''
      runHook preInstall

      mkdir -p $out/bin $out/lib $out/libexec
      install -m755 helios-host $out/libexec/helios-host

      cat > $out/bin/helios-host <<EOF
      #!${pkgs.runtimeShell}
      set -euo pipefail

      exec $out/libexec/helios-host "\$@"
      EOF
      chmod +x $out/bin/helios-host

      copied=0
      while IFS= read -r -d $'\0' lib; do
        cp -d "$lib" $out/lib/
        copied=$((copied + 1))
      done < <(find . \( -type f -o -type l \) -path '*/coyote/*.so*' -print0)

      if [ "$copied" -eq 0 ]; then
        echo "ERROR: no Coyote shared libraries were found under the build tree." >&2
        exit 1
      fi

      lib_path="$out/lib:${
        lib.makeLibraryPath [
          pkgs.boost
          pkgs.stdenv.cc.cc
        ]
      }"
      patchelf --set-rpath "$lib_path" $out/libexec/helios-host

      for so in $out/lib/*.so*; do
        [ -e "$so" ] || continue
        if [ -f "$so" ]; then
          patchelf --set-rpath "$lib_path" "$so" || true
        fi
      done

      runHook postInstall
    '';

    meta = {
      description = "Helios-in-Coyote";
      mainProgram = "helios-host";
      platforms = linuxSystems;
    };
  };
in
{
  inherit
    heliosHost
    ;
}
