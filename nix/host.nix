# The helios-host runner (sw/), with the Coyote host library it links.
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
  rpath = "$out/lib:${
    lib.makeLibraryPath [
      pkgs.boost
      pkgs.stdenv.cc.cc
    ]
  }";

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
      makeWrapper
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
      bash ${./scripts/install-helios-host.sh} $out ${rpath}
      makeWrapper $out/libexec/helios-host $out/bin/helios-host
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
