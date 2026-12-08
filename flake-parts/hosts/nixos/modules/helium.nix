# Helium browser backed by the tree-tabs fork .deb flake input.
{
  inputs,
  pkgs,
  ...
}: let
  # The Helium NixOS module calls `package.override { flags }`, which drops
  # overrideAttrs unless re-applied inside `override`.
  withForkDeb = pkg:
    pkg.overrideAttrs (_: {
      version = "0.22.7.1";
      src = inputs.helium-deb;
    });
  base = pkgs.callPackage "${inputs.helium}/helium.nix" {};
in {
  imports = [inputs.helium.nixosModules.default];

  programs.helium = {
    enable = true;
    package =
      (withForkDeb base)
      // {
        override = args: withForkDeb (base.override args);
      };
  };
}
