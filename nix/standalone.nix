q:
let
  inherit (q)
    codeDistances
    coyoteNix
    coyoteRoot
    doctor
    isX86_64
    lib
    mkHeliosHwSource
    noiseModels
    pkgs
    projectNameForCodeDistance
    tools
    xilinxShareRoot
    ;
  mkHeliosDistanceHwPackages =
    d: noiseModel:
    let
      dStr = toString d;
    in
    coyoteNix.lib.mkCoyoteBoardPackages {
      inherit
        pkgs
        tools
        coyoteRoot
        xilinxShareRoot
        ;
      hwSource = mkHeliosHwSource d noiseModel;
      xilinxShell = doctor.xilinxShell;
      pnamePrefix = "helios-d${dStr}-${noiseModel}";
      projectName = projectNameForCodeDistance d;
      boards = {
        u280 = {
          inherit (doctor.boards.u280) xilinxVersion simXilinxVersion;
        };
        v80 = {
          inherit (doctor.boards.v80) xilinxVersion simXilinxVersion;
        };
      };
    };

  heliosVariantHwPackages = lib.optionalAttrs isX86_64 (
    lib.foldl' (
      acc: d:
      lib.foldl' (
        modelAcc: noiseModel: modelAcc // mkHeliosDistanceHwPackages d noiseModel
      ) acc noiseModels
    ) { } codeDistances
  );

  mkPhenomDistanceHwPackageAliases =
    d:
    let
      dStr = toString d;
      sourcePrefix = "helios-d${dStr}-phenom";
    in
    {
      "helios-d${dStr}-u280" = heliosVariantHwPackages."${sourcePrefix}-u280";
      "helios-d${dStr}-u280-static" = heliosVariantHwPackages."${sourcePrefix}-u280-static";
      "helios-d${dStr}-u280-sim" = heliosVariantHwPackages."${sourcePrefix}-u280-sim";
      "helios-d${dStr}-v80" = heliosVariantHwPackages."${sourcePrefix}-v80";
      "helios-d${dStr}-v80-sim" = heliosVariantHwPackages."${sourcePrefix}-v80-sim";
    };

  heliosPhenomHwPackageAliases = lib.optionalAttrs isX86_64 (
    lib.foldl' (acc: d: acc // mkPhenomDistanceHwPackageAliases d) { } codeDistances
  );

  heliosDistanceHwPackages = heliosVariantHwPackages // heliosPhenomHwPackageAliases;

  heliosDefaultHwPackageAliases =
    lib.optionalAttrs (isX86_64 && builtins.hasAttr "helios-d3-v80" heliosDistanceHwPackages)
      {
        helios-u280 = heliosDistanceHwPackages.helios-d3-u280;
        helios-u280-static = heliosDistanceHwPackages.helios-d3-u280-static;
        helios-u280-sim = heliosDistanceHwPackages.helios-d3-u280-sim;
        helios-v80 = heliosDistanceHwPackages.helios-d3-v80;
        helios-v80-sim = heliosDistanceHwPackages.helios-d3-v80-sim;
      };

  heliosHwPackages = heliosDistanceHwPackages // heliosDefaultHwPackageAliases;
in
{
  inherit
    mkHeliosDistanceHwPackages
    heliosVariantHwPackages
    mkPhenomDistanceHwPackageAliases
    heliosPhenomHwPackageAliases
    heliosDistanceHwPackages
    heliosDefaultHwPackageAliases
    heliosHwPackages
    ;
}
