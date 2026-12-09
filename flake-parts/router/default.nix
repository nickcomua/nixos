# Declarative home router (Zyxel EX5601-T1): port forwards and static DHCP
# reservations. Hosts declare them with the homeRouter options
# (modules/nixos/home-router.nix). This collects them from every NixOS host:
#   nix run .#home-router           show what would change
#   nix run .#home-router -- apply  make the router match
{
  config,
  lib,
  ...
}: let
  router = {
    url = "http://192.168.1.1";
    user = "admin";
    # Bitwarden Secrets Manager secret ZYXEL_ADMIN_PASSWORD (project "alta").
    passwordBwsSecretId = "47518530-2021-4661-8696-b51a0031ab35";
  };

  hostForwards = hostName: cfg:
    lib.mapAttrsToList (name: rule: {
      host = hostName;
      inherit name;
      inherit (rule) description protocol externalPort;
      externalPortEnd = lib.defaultTo rule.externalPort rule.externalPortEnd;
      internalPort = lib.defaultTo rule.externalPort rule.internalPort;
      internalClient = cfg.lanAddress;
    }) (lib.filterAttrs (_: rule: rule.enable) cfg.portForwards);

  hostReservations = hostName: cfg:
    lib.optional (cfg.macAddress != null && cfg.lanAddress != null) {
      host = hostName;
      inherit (cfg) macAddress;
      ipAddress = cfg.lanAddress;
    };

  collect = f:
    lib.concatLists (lib.mapAttrsToList (hostName: host: f hostName host.config.homeRouter)
      config.flake.nixosConfigurations);

  desired = {
    inherit router;
    forwards = collect hostForwards;
    reservations = collect hostReservations;
  };
in {
  perSystem = {pkgs, ...}: let
    desiredFile = pkgs.writeText "home-router.json" (builtins.toJSON desired);
    # The password comes from `bws` on PATH: on the nixos host that is the
    # wrapper that reads the access token from the login keyring. bws is
    # unfree, so it is not bundled here.
    tool =
      pkgs.writers.writePython3Bin "home-router" {
        libraries = [pkgs.python3Packages.pycryptodome];
        flakeIgnore = ["E501" "W503" "W504"];
        makeWrapperArgs = [
          "--set-default"
          "BWS_SERVER_URL"
          "https://vault.bitwarden.eu"
          "--set-default"
          "HOME_ROUTER_CONFIG"
          "${desiredFile}"
        ];
      }
      ./home_router.py;
  in {
    packages.home-router = tool;
    apps.home-router = {
      type = "app";
      program = "${tool}/bin/home-router";
      meta.description = "Sync the home router's port forwards and DHCP reservations with the NixOS configs";
    };
    checks.home-router = pkgs.runCommand "home-router-check" {} ''
      ${tool}/bin/home-router validate
      touch "$out"
    '';
  };
}
