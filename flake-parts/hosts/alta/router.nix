# Alta's settings on the home router. Apply with
# `nix run .#home-router -- apply` (see flake-parts/router).
{
  config,
  lib,
  ...
}: {
  homeRouter = {
    # The router reserves this address for alta's MAC (a static DHCP lease),
    # so alta always gets it while still using DHCP.
    lanAddress = "192.168.1.96";
    # end0's permanent address from the board firmware; the same on every boot.
    macAddress = "7a:28:a2:c7:ea:cb";

    portForwards = {
      ssh = lib.mkIf config.services.openssh.enable {
        externalPort = 22;
        internalPort = lib.head config.services.openssh.ports;
      };
      # nginx: HTTPS for the public services, and redirects from HTTP
      # (public-services.nix).
      http.externalPort = 80;
      https.externalPort = 443;
    };
  };
}
