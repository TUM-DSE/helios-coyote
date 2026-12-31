# `nix fmt` and checks.formatting.
{ pkgs, ... }:
{
  projectRootFile = "flake.nix";
  programs.nixfmt = {
    enable = true;
    package = pkgs.nixfmt-rfc-style;
  };
  programs.ruff-format.enable = true;
  programs.shfmt.enable = true;
}
