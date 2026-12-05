# Helium browser backed by the local CI .deb flake input.
{
  inputs,
  pkgs,
  ...
}: let
  # The Helium NixOS module calls `package.override { flags }`, which drops
  # overrideAttrs unless re-applied inside `override`.
  withLocalDeb = pkg:
    pkg.overrideAttrs (_: {
      src = inputs.helium-deb;
    });
  base = pkgs.callPackage "${inputs.helium}/helium.nix" {};
in {
  imports = [inputs.helium.nixosModules.default];

  programs.helium = {
    enable = true;
    package =
      (withLocalDeb base)
      // {
        override = args: withLocalDeb (base.override args);
      };
  };
}
