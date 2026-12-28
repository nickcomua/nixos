# --- flake.nix
{
  description = "Unified Nix configurations for all machines";

  inputs = {
    # --- BASE ---
    nixpkgs.url = "https://flakehub.com/f/NixOS/nixpkgs/0.1";
    flake-parts = {
      url = "https://flakehub.com/f/hercules-ci/flake-parts/0";
      inputs.nixpkgs-lib.follows = "nixpkgs";
    };

    # --- SHARED ---
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    sops-nix = {
      url = "https://flakehub.com/f/Mic92/sops-nix/0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Declarative disk layout, used by nixos-anywhere to partition copcake.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    determinate = {
      url = "https://flakehub.com/f/DeterminateSystems/determinate/3";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    devenv = {
      url = "github:cachix/devenv";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    devenv-root = {
      url = "file+file:///dev/null";
      flake = false;
    };
    # awl release feed: only changes on a new release, so `nix flake update`
    # bumps awl. Its notes carry the SHA-256 of each binary.
    awl-releases = {
      url = "file+https://github.com/anywherelan/awl/releases.atom";
      flake = false;
    };

    # --- NIXOS (MAIN PC) ---
    nixarchy = {
      url = "github:olafkfreund/nixarchy";
      inputs = {
        nixpkgs.follows = "nixpkgs";
        # Hyprland dlopens the host Mesa driver: both must use the same glibc.
        hyprland.inputs.nixpkgs.follows = "nixpkgs";
        home-manager.follows = "home-manager";
        sops-nix.follows = "sops-nix";
      };
    };
    delta = {
      url = "github:zed-industries/delta-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    helium = {
      url = "github:oxcl/nix-flake-helium-browser";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Tree-tabs fork .deb replacing the upstream .deb fetched by the helium flake.
    helium-deb = {
      url = "file+https://github.com/nickcomua/helium-linux/releases/download/0.23.0.1-tree-tabs/helium-bin_0.23.0.1-1_amd64.deb";
      flake = false;
    };
    prismlauncher-cracked = {
      url = "github:Diegiwg/PrismLauncher-Cracked";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Reverse-engineering MCP server and CLI for coding agents.
    rea = {
      url = "github:morluto/rea";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # --- ALTA (ARM LINUX) ---
    vscode-server.url = "github:nix-community/nixos-vscode-server";
    ssd-doda-bot = {
      url = "github:nickcomua/ssd-doda-bot";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # --- DARWIN ---
    nix-darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-homebrew.url = "github:zhaofengli-wip/nix-homebrew";
    homebrew-core = {
      url = "github:homebrew/homebrew-core";
      flake = false;
    };
    homebrew-cask = {
      url = "github:homebrew/homebrew-cask";
      flake = false;
    };
    homebrew-fuse = {
      url = "github:gromgit/homebrew-fuse";
      flake = false;
    };
    homebrew-openhue = {
      url = "github:openhue/homebrew-cli";
      flake = false;
    };
  };

  # Static fallback caches for machines without Determinate Nix configured yet.
  nixConfig = {
    extra-trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
      "zed.cachix.org-1:/pHQ6dpMsAZk2DiP4WCL0p9YDNKWj2Q5FL20bNmw1cU="
      "nickcomua:Jm9A/GR24HZdL8kAsbjZgki0f3+Kn/41oKp4YrWcQPQ="
    ];
    extra-substituters = [
      "https://cache.nixos.org"
      "https://nix-community.cachix.org"
      "https://devenv.cachix.org"
      "https://zed.cachix.org"
      "https://cache.kaminazuma.com/nickcomua"
    ];
    extra-experimental-features = [
      "nix-command"
      "flakes"
    ];
  };

  outputs = inputs @ {flake-parts, ...}: let
    inherit (inputs.nixpkgs) lib;
    inherit (import ./flake-parts/_bootstrap.nix {inherit lib;}) loadParts;
  in
    flake-parts.lib.mkFlake {inherit inputs;} {
      debug = true;
      imports = loadParts ./flake-parts;
    };
}
