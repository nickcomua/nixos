# --- flake-parts/modules/home-manager/default.nix
{lib, ...}: {
  options.flake.homeModules = lib.mkOption {
    type = with lib.types; lazyAttrsOf unspecified;
    default = {};
  };

  config.flake.homeModules = {
    shared = import ./shared;
    shared-zsh = import ./shared/zsh.nix;
    shared-packages = import ./shared/packages.nix;

    darwin-common = import ./darwin/common.nix;
    linux-common = import ./linux/common.nix;

    nixarchy = ./nixarchy;
  };
}
