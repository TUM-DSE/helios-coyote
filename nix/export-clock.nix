q:
let
  inherit (q)
    heliosD9CircuitV80RecurrenceGroupLocalityApp
    pkgs
    ;
  heliosD9V80ExportClockCheck =
    let
      app = heliosD9CircuitV80RecurrenceGroupLocalityApp;
    in
    assert app.heliosPhysicalProfile.clockPeriodNs == 4;
    pkgs.runCommand "helios-d9-v80-export-clock-check" { } ''
      shell=${app.coyoteTwoStage.shellPackage}
      grep -Fx 'set(ACLK_F 250)' "$shell/export.cmake" >/dev/null
      grep -Fx 'set(NCLK_F 250)' "$shell/export.cmake" >/dev/null
      grep -Fx 'set(UCLK_F 250)' "$shell/export.cmake" >/dev/null
      touch "$out"
    '';
in
{
  inherit
    heliosD9V80ExportClockCheck
    ;
}
