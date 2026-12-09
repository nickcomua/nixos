# This host's settings on the home router: a static DHCP reservation for its
# address, and port forwards to it. The flake collects them from every NixOS
# host (flake-parts/router), and `nix run .#home-router -- apply` writes them
# to the router.
{
  config,
  lib,
  ...
}: let
  inherit (lib) mkOption types;
  cfg = config.homeRouter;
in {
  options.homeRouter = {
    lanAddress = mkOption {
      type = types.nullOr types.str;
      default = null;
      example = "192.168.1.96";
      description = "This host's IPv4 address on the home LAN. Its port forwards point here.";
    };

    macAddress = mkOption {
      type = types.nullOr (types.strMatching "([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}");
      default = null;
      example = "7a:28:a2:c7:ea:cb";
      description = ''
        MAC address of this host's LAN interface. When set, the router
        reserves lanAddress for it (a static DHCP lease), so the host keeps
        that address while still using DHCP.
      '';
    };

    portForwards = mkOption {
      default = {};
      description = "Router port forwards to this host, keyed by a short name.";
      type = types.attrsOf (types.submodule ({name, ...}: {
        options = {
          enable = mkOption {
            type = types.bool;
            default = true;
            description = "Whether the router should have this forward.";
          };
          description = mkOption {
            type = types.str;
            default = "${config.networking.hostName} ${name}";
            description = "Rule name shown in the router's web UI.";
          };
          protocol = mkOption {
            type = types.enum ["tcp" "udp" "both"];
            default = "tcp";
          };
          externalPort = mkOption {
            type = types.port;
            description = "Public port (first port of a range).";
          };
          externalPortEnd = mkOption {
            type = types.nullOr types.port;
            default = null;
            description = "Last public port of a range; null forwards one port.";
          };
          internalPort = mkOption {
            type = types.nullOr types.port;
            default = null;
            description = "Port on this host (first of a range); null uses externalPort.";
          };
        };
      }));
    };
  };

  config.assertions =
    [
      {
        assertion = cfg.portForwards == {} || cfg.lanAddress != null;
        message = "homeRouter.portForwards needs homeRouter.lanAddress, the address the router forwards to.";
      }
      {
        assertion = cfg.macAddress == null || cfg.lanAddress != null;
        message = "homeRouter.macAddress needs homeRouter.lanAddress, the address to reserve.";
      }
    ]
    ++ lib.mapAttrsToList (name: rule: {
      assertion = rule.externalPortEnd == null || rule.externalPortEnd >= rule.externalPort;
      message = "homeRouter.portForwards.${name}: externalPortEnd is below externalPort.";
    })
    cfg.portForwards;
}
